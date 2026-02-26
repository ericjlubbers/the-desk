# =============================================================================
# The Desk - Management Shortcuts
# =============================================================================
# Add these to your ~/.bashrc or ~/.zshrc file on your LOCAL machine
# Then run: source ~/.bashrc (or source ~/.zshrc)
# =============================================================================

# -----------------------------------------------------------------------------
# SSH Access
# -----------------------------------------------------------------------------

# SSH into The Desk VM
alias desk-ssh='gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap --project=the-desk-484516'

# Open Homarr dashboard (run this, then open http://localhost:7575)
alias desk-homarr='gcloud compute start-iap-tunnel the-desk-vm 7575 --local-host-port=localhost:7575 --zone=us-central1-a --project=the-desk-484516'

# -----------------------------------------------------------------------------
# Service Management (run these after SSH'ing in, or use desk-cmd)
# -----------------------------------------------------------------------------

# Quick command executor - runs a command on the VM without staying logged in
desk-cmd() {
    gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap --project=the-desk-484516 --command="$1"
}

# Start Outline
alias desk-start='desk-cmd "cd /opt/the-desk && sudo docker compose up -d outline"'

# Stop Outline
alias desk-stop='desk-cmd "cd /opt/the-desk && sudo docker compose down outline"'

# Restart Outline
alias desk-restart='desk-cmd "cd /opt/the-desk && sudo docker compose down outline && sudo docker compose up -d outline"'

# Restart all services
alias desk-restart-all='desk-cmd "cd /opt/the-desk && sudo docker compose down && sudo docker compose up -d"'

# -----------------------------------------------------------------------------
# Logs
# -----------------------------------------------------------------------------

# View recent Outline logs
alias desk-logs='desk-cmd "cd /opt/the-desk && sudo docker compose logs outline --tail=50"'

# Follow live Outline logs (Ctrl+C to exit)
alias desk-logs-live='gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap --project=the-desk-484516 --command="cd /opt/the-desk && sudo docker compose logs -f outline"'

# View all container logs
alias desk-logs-all='desk-cmd "cd /opt/the-desk && sudo docker compose logs --tail=30"'

# -----------------------------------------------------------------------------
# Status & Health
# -----------------------------------------------------------------------------

# Check container status
alias desk-status='desk-cmd "cd /opt/the-desk && sudo docker compose ps"'

# Health check
alias desk-health='desk-cmd "curl -s -o /dev/null -w \"%{http_code}\" http://localhost:3000/_health && echo \"\""'

# Check disk usage
alias desk-disk='desk-cmd "df -h /mnt/data"'

# -----------------------------------------------------------------------------
# Configuration
# -----------------------------------------------------------------------------

# View current .env (careful - contains secrets)
alias desk-config='desk-cmd "sudo cat /opt/the-desk/.env"'

# Edit .env file (opens interactive session)
alias desk-config-edit='gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap --project=the-desk-484516 --command="sudo nano /opt/the-desk/.env"'

# -----------------------------------------------------------------------------
# Backups
# -----------------------------------------------------------------------------

# Create a manual backup snapshot
desk-backup() {
    local snapshot_name="the-desk-manual-$(date +%Y%m%d-%H%M%S)"
    echo "Creating snapshot: $snapshot_name"
    gcloud compute disks snapshot the-desk-data \
        --zone=us-central1-a \
        --snapshot-names="$snapshot_name" \
        --project=the-desk-484516
    echo "Backup complete!"
}

# List recent backups
alias desk-backups='gcloud compute snapshots list --filter="name~the-desk" --project=the-desk-484516 --sort-by=~creationTimestamp --limit=10'

# -----------------------------------------------------------------------------
# Updates
# -----------------------------------------------------------------------------

# Update Outline to latest version
alias desk-update='desk-cmd "cd /opt/the-desk && sudo docker compose pull outline && sudo docker compose down outline && sudo docker compose up -d outline"'

# -----------------------------------------------------------------------------
# Troubleshooting
# -----------------------------------------------------------------------------

# Fix file permissions (if uploads fail)
alias desk-fix-perms='desk-cmd "sudo chmod -R 777 /mnt/data/outline"'

# Restart Docker service (nuclear option)
alias desk-restart-docker='desk-cmd "sudo systemctl restart docker && cd /opt/the-desk && sudo docker compose up -d"'

# -----------------------------------------------------------------------------
# MinIO Recovery from GCP Snapshots
# -----------------------------------------------------------------------------

# List available snapshots and their suffixes
alias desk-minio-snapshots='./scripts/minio-recovery.sh list-snapshots'

# List MinIO files in a snapshot vs. live (pass snapshot suffix as arg)
# Usage: desk-minio-list w23pfuv9
desk-minio-list() {
    ./scripts/minio-recovery.sh list-files "${1:?Usage: desk-minio-list <snapshot-suffix>}"
}

# Dry-run: show what files would be copied from a snapshot (no changes)
# Usage: desk-minio-dryrun w23pfuv9
desk-minio-dryrun() {
    ./scripts/minio-recovery.sh dry-run "${1:?Usage: desk-minio-dryrun <snapshot-suffix>}"
}

# Recover missing MinIO files from a snapshot
# Usage: desk-minio-recover w23pfuv9
desk-minio-recover() {
    ./scripts/minio-recovery.sh recover "${1:?Usage: desk-minio-recover <snapshot-suffix>}"
}

# Detach and delete recovery disk (always run after recovery)
alias desk-minio-cleanup='./scripts/minio-recovery.sh cleanup'

# Verify: compare DB attachment count vs live MinIO files
alias desk-minio-verify='./scripts/minio-recovery.sh verify'

# Check current MinIO files on live VM
alias desk-minio-ls='desk-cmd "find /mnt/data/minio/outline-data/uploads -type f | sort"'

# Check DB attachment count
alias desk-minio-dbcheck='desk-cmd "sudo docker exec postgres psql -U outline -d outline -c \"SELECT id, key, size FROM attachments ORDER BY \\\"createdAt\\\";\""'

# =============================================================================
# Quick Reference
# =============================================================================
#
# desk-ssh          - SSH into the VM
# desk-homarr       - Open Homarr dashboard tunnel
#
# desk-start        - Start Outline
# desk-stop         - Stop Outline  
# desk-restart      - Restart Outline
# desk-restart-all  - Restart all services
#
# desk-logs         - View recent logs
# desk-logs-live    - Follow live logs (Ctrl+C to exit)
# desk-status       - Check container status
# desk-health       - Quick health check
#
# desk-config       - View .env file
# desk-config-edit  - Edit .env file
#
# desk-backup       - Create manual backup
# desk-backups      - List recent backups
#
# desk-update       - Update Outline to latest
# desk-fix-perms    - Fix upload permissions
#
# =============================================================================