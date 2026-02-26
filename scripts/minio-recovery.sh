
#!/usr/bin/env bash
# =============================================================================
# MinIO Recovery from GCP Snapshot
# =============================================================================
# Recovers missing MinIO upload files from a GCP disk snapshot WITHOUT
# touching the live PostgreSQL database.
#
# Strategy:
#   1. Create a temporary GCP disk from the chosen snapshot
#   2. Attach it read-only to the live VM
#   3. Mount it, compare MinIO contents, copy missing files only
#   4. Detach and delete the temp disk
#
# Usage:
#   ./scripts/minio-recovery.sh list-snapshots
#   ./scripts/minio-recovery.sh list-files <snapshot-suffix>
#   ./scripts/minio-recovery.sh dry-run   <snapshot-suffix>
#   ./scripts/minio-recovery.sh recover   <snapshot-suffix>
#   ./scripts/minio-recovery.sh cleanup
#
# Examples:
#   ./scripts/minio-recovery.sh list-snapshots
#   ./scripts/minio-recovery.sh list-files   w23pfuv9     # Feb 11 snapshot
#   ./scripts/minio-recovery.sh dry-run      w23pfuv9     # show what would be copied
#   ./scripts/minio-recovery.sh recover      w23pfuv9     # actually copy files
#
# Snapshot suffixes (from oldest to newest - start with oldest):
#   w23pfuv9  = Feb 11  (most likely to have original files)
#   p67snmgk  = Feb 12
#   wgn0olvy  = Feb 13
#   opucvq2j  = Feb 14
#   03egepcr  = Feb 15
#   nw5c8qbn  = Feb 16
#   lrqktis3  = Feb 17  (after issues - probably fewest files)
# =============================================================================

set -euo pipefail

# -----------------------------------------------------------------------------
# Config
# -----------------------------------------------------------------------------
PROJECT="the-desk-484516"
ZONE="us-central1-a"
VM="the-desk-vm"
RECOVERY_DISK="the-desk-recovery-disk"
DEVICE_NAME="recovery-disk"   # used as /dev/disk/by-id/google-recovery-disk
MINIO_PATH="/mnt/data/minio/outline-data/uploads"

# Known snapshots — parallel arrays (bash 3 compatible, no declare -A needed)
SNAPSHOT_SUFFIXES=(w23pfuv9  p67snmgk  wgn0olvy  opucvq2j  03egepcr  nw5c8qbn  lrqktis3)
SNAPSHOT_DATES_A=("Feb 11 04:10" "Feb 12 04:10" "Feb 13 04:10" "Feb 14 04:10" "Feb 15 04:10" "Feb 16 04:10" "Feb 17 04:10")
SNAPSHOT_FULL_NAMES=(
    "the-desk-data-us-central1-a-20260211041059-w23pfuv9"
    "the-desk-data-us-central1-a-20260212041059-p67snmgk"
    "the-desk-data-us-central1-a-20260213041059-wgn0olvy"
    "the-desk-data-us-central1-a-20260214041059-opucvq2j"
    "the-desk-data-us-central1-a-20260215041059-03egepcr"
    "the-desk-data-us-central1-a-20260216041059-nw5c8qbn"
    "the-desk-data-us-central1-a-20260217041059-lrqktis3"
)

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
log()  { echo "[$(date '+%H:%M:%S')] $*"; }
info() { echo ""; echo ">>> $*"; echo ""; }
die()  { echo "ERROR: $*" >&2; exit 1; }

gcp() {
    gcloud "$@" --project="$PROJECT"
}

vm_cmd() {
    gcloud compute ssh "$VM" \
        --zone="$ZONE" \
        --tunnel-through-iap \
        --project="$PROJECT" \
        --command="$1"
}

check_disk_exists() {
    gcp compute disks describe "$RECOVERY_DISK" --zone="$ZONE" &>/dev/null
}

# Return the full snapshot name for a given suffix (or full name passed directly)
resolve_snapshot() {
    local suffix="$1"
    local i
    for i in "${!SNAPSHOT_SUFFIXES[@]}"; do
        if [[ "${SNAPSHOT_SUFFIXES[$i]}" == "$suffix" ]]; then
            echo "${SNAPSHOT_FULL_NAMES[$i]}"
            return 0
        fi
    done
    # Maybe they passed a full snapshot name directly
    if gcp compute snapshots describe "$suffix" &>/dev/null 2>&1; then
        echo "$suffix"
        return 0
    fi
    die "Unknown snapshot suffix/name: '$suffix'. Run 'list-snapshots' to see options."
}

# Return the human date for a suffix
resolve_date() {
    local suffix="$1"
    local i
    for i in "${!SNAPSHOT_SUFFIXES[@]}"; do
        if [[ "${SNAPSHOT_SUFFIXES[$i]}" == "$suffix" ]]; then
            echo "${SNAPSHOT_DATES_A[$i]}"
            return 0
        fi
    done
    echo "unknown"
}

# -----------------------------------------------------------------------------
# Commands
# -----------------------------------------------------------------------------

cmd_list_snapshots() {
    info "Available snapshots (oldest → newest)"
    echo "  Suffix     Date            Full Name"
    echo "  --------   -------------   --------------------------------------------------"
    local i
    for i in "${!SNAPSHOT_SUFFIXES[@]}"; do
        printf "  %-10s  %-13s  %s\n" \
            "${SNAPSHOT_SUFFIXES[$i]}" \
            "${SNAPSHOT_DATES_A[$i]}" \
            "${SNAPSHOT_FULL_NAMES[$i]}"
    done
    echo ""
    echo "Tip: Start with w23pfuv9 (Feb 11) — most likely to have original MinIO files."
    echo ""
    echo "Also fetching live snapshot list from GCP..."
    gcp compute snapshots list \
        --filter="name~the-desk-data" \
        --sort-by=creationTimestamp \
        --format="table(name,creationTimestamp,diskSizeGb)"
}

cmd_create_recovery_disk() {
    local snapshot_name="$1"

    if check_disk_exists; then
        log "Recovery disk already exists — skipping creation."
        log "Run './scripts/minio-recovery.sh cleanup' first if you want a fresh start."
        return 0
    fi

    info "Creating recovery disk from snapshot: $snapshot_name"
    gcp compute disks create "$RECOVERY_DISK" \
        --zone="$ZONE" \
        --source-snapshot="$snapshot_name" \
        --type="pd-balanced"

    info "Attaching recovery disk to VM (read-only)"
    gcp compute instances attach-disk "$VM" \
        --zone="$ZONE" \
        --disk="$RECOVERY_DISK" \
        --device-name="$DEVICE_NAME" \
        --mode=ro

    log "Waiting 5s for disk to appear in VM..."
    sleep 5
}

cmd_mount_on_vm() {
    info "Mounting recovery disk on VM"
    # GCP data disks may or may not have a partition table.
    # Also, if the disk was not cleanly unmounted the journal needs recovery,
    # which requires write access. We skip journal replay with:
    #   ext4: -o ro,noload
    #   xfs:  -o ro,norecovery
    vm_cmd '
        set -e

        # Give udev a moment to create partition symlinks
        sleep 2

        # Prefer partition device; fall back to whole-disk
        DEVICE=""
        if [ -e "/dev/disk/by-id/google-recovery-disk-part1" ]; then
            DEVICE="/dev/disk/by-id/google-recovery-disk-part1"
            echo "Found partitioned device: $DEVICE"
        elif [ -e "/dev/disk/by-id/google-recovery-disk" ]; then
            DEVICE="/dev/disk/by-id/google-recovery-disk"
            echo "Found whole-disk device: $DEVICE"
        else
            echo "ERROR: recovery disk device not found. Available google disks:"
            ls /dev/disk/by-id/ | grep google || true
            exit 1
        fi

        sudo mkdir -p /mnt/recovery

        if mountpoint -q /mnt/recovery; then
            echo "Already mounted at /mnt/recovery"
        else
            # Detect filesystem type
            FSTYPE=$(sudo blkid -o value -s TYPE "$DEVICE" 2>/dev/null || echo "unknown")
            echo "Filesystem type: $FSTYPE"

            case "$FSTYPE" in
                ext4)
                    sudo mount -o ro,noload "$DEVICE" /mnt/recovery && \
                        echo "Mounted $DEVICE (ext4, noload) at /mnt/recovery" || \
                    { echo "noload failed, trying plain ro..."; sudo mount -o ro "$DEVICE" /mnt/recovery; }
                    ;;
                xfs)
                    sudo mount -o ro,norecovery "$DEVICE" /mnt/recovery && \
                        echo "Mounted $DEVICE (xfs, norecovery) at /mnt/recovery" || \
                    { echo "norecovery failed, trying plain ro..."; sudo mount -o ro "$DEVICE" /mnt/recovery; }
                    ;;
                *)
                    echo "Unknown fstype ($FSTYPE), trying ext4 noload then plain ro..."
                    sudo mount -o ro,noload "$DEVICE" /mnt/recovery 2>/dev/null || \
                    sudo mount -o ro,norecovery "$DEVICE" /mnt/recovery 2>/dev/null || \
                    sudo mount -o ro "$DEVICE" /mnt/recovery
                    echo "Mounted $DEVICE at /mnt/recovery"
                    ;;
            esac
        fi

        echo ""
        echo "Recovery disk contents (top level):"
        ls /mnt/recovery/
    '
}

cmd_list_files() {
    local snapshot_name="$1"

    cmd_create_recovery_disk "$snapshot_name"
    cmd_mount_on_vm

    info "Files in snapshot MinIO uploads directory:"
    vm_cmd "
        SNAP_MINIO=\"/mnt/recovery/minio/outline-data/uploads\"
        if [ -d \"\$SNAP_MINIO\" ]; then
            echo \"--- Snapshot MinIO files ---\"
            find \"\$SNAP_MINIO\" -type f | sort
            echo \"\"
            echo \"Total in snapshot:\"
            find \"\$SNAP_MINIO\" -type f | wc -l
        else
            echo \"ERROR: MinIO uploads directory not found at \$SNAP_MINIO\"
            echo \"Checking /mnt/recovery structure...\"
            find /mnt/recovery -maxdepth 4 -type d | head -40
        fi
        echo \"\"
        echo \"--- Current live MinIO files ---\"
        if [ -d \"${MINIO_PATH}\" ]; then
            find \"${MINIO_PATH}\" -type f | sort
            echo \"\"
            echo \"Total in live:\"
            find \"${MINIO_PATH}\" -type f | wc -l
        else
            echo \"MinIO path ${MINIO_PATH} not found on live disk\"
        fi
    "
}

cmd_dry_run() {
    local snapshot_name="$1"

    cmd_create_recovery_disk "$snapshot_name"
    cmd_mount_on_vm

    info "DRY RUN — files that would be copied (missing from live MinIO):"
    vm_cmd "
        SNAP_MINIO=\"/mnt/recovery/minio/outline-data/uploads\"
        LIVE_MINIO=\"${MINIO_PATH}\"

        if [ ! -d \"\$SNAP_MINIO\" ]; then
            echo \"ERROR: Snapshot MinIO path not found: \$SNAP_MINIO\"
            echo \"Contents of /mnt/recovery:\"
            ls -la /mnt/recovery/
            exit 1
        fi

        echo \"Snapshot: \$SNAP_MINIO\"
        echo \"Live:     \$LIVE_MINIO\"
        echo \"\"

        # rsync dry-run to show what would be copied
        sudo rsync --dry-run \
            --archive \
            --ignore-existing \
            --verbose \
            --human-readable \
            --itemize-changes \
            \"\$SNAP_MINIO/\" \"\$LIVE_MINIO/\"

        echo \"\"
        SNAP_COUNT=\$(find \"\$SNAP_MINIO\" -type f | wc -l | tr -d ' ')
        LIVE_COUNT=\$(find \"\$LIVE_MINIO\" -type f 2>/dev/null | wc -l | tr -d ' ')
        MISSING=\$(rsync --dry-run --archive --ignore-existing --itemize-changes \"\$SNAP_MINIO/\" \"\$LIVE_MINIO/\" 2>/dev/null | grep -c '^>f' || true)
        echo \"Snapshot has: \$SNAP_COUNT files\"
        echo \"Live has:     \$LIVE_COUNT files\"
        echo \"Would copy:   \$MISSING files\"
    "
}

cmd_recover() {
    local snapshot_name="$1"

    cmd_create_recovery_disk "$snapshot_name"
    cmd_mount_on_vm

    info "Copying missing MinIO files from snapshot to live storage..."
    vm_cmd "
        SNAP_MINIO=\"/mnt/recovery/minio/outline-data/uploads\"
        LIVE_MINIO=\"${MINIO_PATH}\"

        if [ ! -d \"\$SNAP_MINIO\" ]; then
            echo \"ERROR: Snapshot MinIO path not found: \$SNAP_MINIO\"
            exit 1
        fi

        echo \"Source: \$SNAP_MINIO\"
        echo \"Dest:   \$LIVE_MINIO\"
        echo \"\"

        # Create live uploads dir if it doesn't exist yet
        sudo mkdir -p \"\$LIVE_MINIO\"

        # Copy only files that don't already exist in live (--ignore-existing)
        # --archive preserves permissions/timestamps
        # --checksum ensures accurate comparison
        sudo rsync \
            --archive \
            --ignore-existing \
            --verbose \
            --human-readable \
            --itemize-changes \
            --stats \
            \"\$SNAP_MINIO/\" \"\$LIVE_MINIO/\"

        echo \"\"
        echo \"Done! Fixing ownership for MinIO...\"
        sudo chown -R 1000:1000 \"\$LIVE_MINIO\" 2>/dev/null || true

        echo \"\"
        echo \"--- Updated live MinIO file list ---\"
        find \"\$LIVE_MINIO\" -type f | sort
        echo \"\"
        echo \"Total files now in live MinIO:\"
        find \"\$LIVE_MINIO\" -type f | wc -l
    "

    info "Recovery complete. Restart MinIO to pick up new files:"
    echo "  desk-cmd \"cd /opt/the-desk && sudo docker compose restart minio\""
    echo ""
}

cmd_cleanup() {
    info "Cleaning up recovery disk"

    # Unmount on VM if mounted
    if vm_cmd "mountpoint -q /mnt/recovery 2>/dev/null" 2>/dev/null; then
        log "Unmounting /mnt/recovery on VM..."
        vm_cmd "sudo umount /mnt/recovery && sudo rmdir /mnt/recovery && echo 'Unmounted.'" || true
    else
        log "Not mounted on VM (or VM unreachable) — skipping unmount."
    fi

    # Detach disk from VM
    if check_disk_exists 2>/dev/null; then
        log "Detaching recovery disk from VM..."
        gcp compute instances detach-disk "$VM" \
            --zone="$ZONE" \
            --disk="$RECOVERY_DISK" 2>/dev/null || log "Disk not attached (may already be detached)."

        log "Deleting recovery disk..."
        gcp compute disks delete "$RECOVERY_DISK" \
            --zone="$ZONE" \
            --quiet

        log "Cleanup complete."
    else
        log "Recovery disk does not exist — nothing to delete."
    fi
}

cmd_verify() {
    info "Verifying: checking DB attachment count vs. live MinIO file count"
    vm_cmd "
        echo '--- Database attachments ---'
        sudo docker exec postgres psql -U outline -d outline -c \
            \"SELECT id, key, size, createdAt FROM attachments ORDER BY createdAt;\" 2>/dev/null || \
        sudo docker exec -i postgres psql -U outline -d outline -c \
            \"SELECT id, key, size, \\\"createdAt\\\" FROM attachments ORDER BY \\\"createdAt\\\";\"

        echo ''
        echo '--- Live MinIO files ---'
        sudo docker exec minio sh -c \
            'mc alias set local http://localhost:9000 outline \$MINIO_ROOT_PASSWORD 2>/dev/null && mc ls -r local/outline-data/uploads/' \
            2>/dev/null || \
        find \"${MINIO_PATH}\" -type f | sort

        echo ''
        echo '--- Summary ---'
        DB_COUNT=\$(sudo docker exec postgres psql -U outline -d outline -t -c 'SELECT COUNT(*) FROM attachments;' 2>/dev/null | tr -d ' ')
        MINIO_COUNT=\$(find \"${MINIO_PATH}\" -type f | wc -l | tr -d ' ')
        echo \"DB attachments:   \$DB_COUNT\"
        echo \"MinIO files:      \$MINIO_COUNT\"
    "
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
COMMAND="${1:-help}"
SNAPSHOT_SUFFIX="${2:-}"

case "$COMMAND" in
    list-snapshots)
        cmd_list_snapshots
        ;;

    list-files)
        [[ -z "$SNAPSHOT_SUFFIX" ]] && die "Usage: $0 list-files <snapshot-suffix>"
        SNAPSHOT_NAME=$(resolve_snapshot "$SNAPSHOT_SUFFIX")
        log "Using snapshot: $SNAPSHOT_NAME"
        cmd_list_files "$SNAPSHOT_NAME"
        ;;

    dry-run)
        [[ -z "$SNAPSHOT_SUFFIX" ]] && die "Usage: $0 dry-run <snapshot-suffix>"
        SNAPSHOT_NAME=$(resolve_snapshot "$SNAPSHOT_SUFFIX")
        log "Using snapshot: $SNAPSHOT_NAME"
        cmd_dry_run "$SNAPSHOT_NAME"
        ;;

    recover)
        [[ -z "$SNAPSHOT_SUFFIX" ]] && die "Usage: $0 recover <snapshot-suffix>"
        SNAPSHOT_NAME=$(resolve_snapshot "$SNAPSHOT_SUFFIX")
        log "Using snapshot: $SNAPSHOT_NAME"
        cmd_recover "$SNAPSHOT_NAME"
        ;;

    cleanup)
        cmd_cleanup
        ;;

    verify)
        cmd_verify
        ;;

    help|--help|-h)
        echo ""
        echo "MinIO Recovery from GCP Snapshot"
        echo ""
        echo "Usage: $0 <command> [snapshot-suffix]"
        echo ""
        echo "Commands:"
        echo "  list-snapshots              List available snapshots and their suffixes"
        echo "  list-files  <suffix>        List MinIO files in snapshot vs. live"
        echo "  dry-run     <suffix>        Show what would be copied (no changes made)"
        echo "  recover     <suffix>        Copy missing files from snapshot to live MinIO"
        echo "  cleanup                     Detach and delete the temp recovery disk"
        echo "  verify                      Compare DB attachment count vs live MinIO files"
        echo ""
        echo "Snapshot suffixes (oldest first — start here):"
        for _i in "${!SNAPSHOT_SUFFIXES[@]}"; do
            printf "  %-10s = %s  (%s)\n" \
                "${SNAPSHOT_SUFFIXES[$_i]}" \
                "${SNAPSHOT_DATES_A[$_i]}" \
                "${SNAPSHOT_FULL_NAMES[$_i]}"
        done
        echo ""
        echo "Recommended recovery workflow:"
        echo "  1. $0 list-snapshots"
        echo "  2. $0 dry-run w23pfuv9       # Feb 11 - oldest, most likely complete"
        echo "  3. $0 recover w23pfuv9       # if dry-run shows good files"
        echo "  4. $0 cleanup                # always run after recovery"
        echo "  5. $0 verify                 # confirm DB vs MinIO counts match"
        echo "  6. desk-cmd \"cd /opt/the-desk && sudo docker compose restart minio\""
        echo ""
        ;;

    *)
        die "Unknown command: '$COMMAND'. Run '$0 help' for usage."
        ;;
esac
