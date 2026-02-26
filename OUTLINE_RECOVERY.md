# Outline Recovery - Status as of Feb 17, 2026

**URL:** https://desk.coloradosun.com  
**GCP Project:** the-desk-484516  
**VM:** the-desk-vm (us-central1-a)

## Current Status: WORKING (with missing media)

- **Login:** Working via Google OAuth
- **Documents:** All preserved in PostgreSQL
- **Media/Attachments:** Some files missing from MinIO storage

## What Happened

1. Boot disk was full (10GB) → Expanded to 20GB → VM restarted
2. Docker auto-pulled `:latest` images on restart
3. New Outline ran irreversible database migrations (removed `isAdmin` column)
4. Required new 64-char hex `SECRET_KEY` (old was 32-char alphanumeric)
5. Multiple snapshot restores during troubleshooting affected MinIO data
6. Fixed by running `reset-encrypted-data.js` script to regenerate user JWT secrets

## Remaining Issue: Missing Media

**Database shows 25 attachments, MinIO only has 6 files.**

Example missing file:
- ID: `20c3b2d4-14ee-4324-90cd-901dad474381`
- Key: `uploads/a835250d-d885-4832-ab33-e3235e2bd25e/20c3b2d4-14ee-4324-90cd-901dad474381/CleanShot 2026-01-20 at 08.37.44.mp4`
- Size: 8,436,104 bytes (8.4MB)
- URL pattern: `https://desk.coloradosun.com/api/attachments.redirect?id=20c3b2d4-14ee-4324-90cd-901dad474381`

Files that exist in MinIO (from Jan 16):
```
uploads/82187878-977d-4ff3-a04a-7a0902223426/ (3 files, ~30KB each)
uploads/a835250d-d885-4832-ab33-e3235e2bd25e/ (3 files, ~10KB each)
```

## Available Snapshots

```
the-desk-data-us-central1-a-20260217041059-lrqktis3  (Feb 17, 4:10 AM - after issues started)
the-desk-data-us-central1-a-20260216041059-nw5c8qbn  (Feb 16, 4:10 AM)
the-desk-data-us-central1-a-20260215041059-03egepcr  (Feb 15, 4:10 AM)
the-desk-data-us-central1-a-20260214041059-opucvq2j  (Feb 14)
the-desk-data-us-central1-a-20260213041059-wgn0olvy  (Feb 13)
the-desk-data-us-central1-a-20260212041059-p67snmgk  (Feb 12)
the-desk-data-us-central1-a-20260211041059-w23pfuv9  (Feb 11)
```

## Key Discovery

All snapshots have the same migrated database schema (no `isAdmin` column), which means Outline must run as `:latest`. Older snapshots won't help with the database/auth issue but **might** have the missing MinIO files.

## MinIO Recovery Plan

**Goal:** Recover missing MinIO files from GCP snapshots without touching the live PostgreSQL database.

**Strategy:** Create a temporary GCP disk from an older snapshot, attach it read-only to the live VM, copy only the missing files, then delete the temp disk. PostgreSQL is on a separate path (`/mnt/data/postgres/`) and is never touched.

### Recovery Script

```bash
# Make script executable (one-time)
chmod +x scripts/minio-recovery.sh

# Full workflow:
# 1. See available snapshots
./scripts/minio-recovery.sh list-snapshots

# 2. See what's in the Feb 11 snapshot vs. live MinIO (best starting point)
./scripts/minio-recovery.sh list-files w23pfuv9

# 3. Dry-run — shows exactly which files would be copied (no changes made)
./scripts/minio-recovery.sh dry-run w23pfuv9

# 4. If dry-run looks good, actually copy missing files
./scripts/minio-recovery.sh recover w23pfuv9

# 5. ALWAYS clean up the temp recovery disk after (incurs GCP cost while attached)
./scripts/minio-recovery.sh cleanup

# 6. Verify DB vs. MinIO counts match
./scripts/minio-recovery.sh verify

# 7. Restart MinIO so it picks up the new files
desk-cmd "cd /opt/the-desk && sudo docker compose restart minio"
```

### If Feb 11 Snapshot Doesn't Have All Files

Try multiple snapshots in order (each `recover` run only adds missing files, so it's safe to run multiple times):

```bash
# Try each snapshot from oldest to newest until you have all 25 files
for SUFFIX in w23pfuv9 p67snmgk wgn0olvy opucvq2j 03egepcr nw5c8qbn lrqktis3; do
    echo "=== Trying $SUFFIX ==="
    ./scripts/minio-recovery.sh recover $SUFFIX
    ./scripts/minio-recovery.sh cleanup
    ./scripts/minio-recovery.sh verify
    echo ""
done
```

### Snapshot Suffixes

| Suffix     | Date            | Note |
|------------|-----------------|------|
| `w23pfuv9` | Feb 11 04:10 AM | **Start here** — oldest, pre-issues |
| `p67snmgk` | Feb 12 04:10 AM | |
| `wgn0olvy` | Feb 13 04:10 AM | |
| `opucvq2j` | Feb 14 04:10 AM | |
| `03egepcr` | Feb 15 04:10 AM | |
| `nw5c8qbn` | Feb 16 04:10 AM | |
| `lrqktis3` | Feb 17 04:10 AM | Post-issues, likely fewest files |

### Shortcuts (source desk-shortcuts.sh first)

```bash
desk-minio-snapshots            # list all snapshots
desk-minio-list    w23pfuv9     # list files in snapshot vs. live
desk-minio-dryrun  w23pfuv9     # dry-run: what would be copied
desk-minio-recover w23pfuv9     # copy missing files
desk-minio-cleanup              # delete temp recovery disk
desk-minio-verify               # compare DB vs MinIO counts
desk-minio-ls                   # list current live MinIO files
desk-minio-dbcheck              # list DB attachments
```

### Safety Notes

- The recovery disk is attached **read-only** — the snapshot is never modified
- `--ignore-existing` means live files are **never overwritten**
- PostgreSQL data at `/mnt/data/postgres/` is completely untouched
- The temp recovery disk costs ~$0.10/GB/month — always run `cleanup` when done

## Useful Commands

```bash
# SSH into VM
desk-ssh

# Check status
desk-status

# View logs
desk-logs
desk-logs-all

# Check MinIO files
desk-cmd "sudo docker exec minio sh -c 'mc alias set local http://localhost:9000 outline \$MINIO_ROOT_PASSWORD && mc ls -r local/outline-data/uploads/'"

# Check attachments in database
desk-cmd "sudo docker exec postgres psql -U outline -d outline -c \"SELECT id, key, size FROM attachments;\""

# Check specific attachment
desk-cmd "sudo docker exec postgres psql -U outline -d outline -c \"SELECT * FROM attachments WHERE id = 'ATTACHMENT_ID';\""

# Restart services
desk-restart-all

# Reset user auth (if login breaks again)
desk-ssh
sudo docker exec -it outline node ./build/server/scripts/reset-encrypted-data.js
```

## Files Location on VM

- Docker compose: `/opt/the-desk/docker-compose.yml`
- Environment: `/opt/the-desk/.env`
- Data disk: `/mnt/data/`
  - PostgreSQL: `/mnt/data/postgres/`
  - MinIO: `/mnt/data/minio/outline-data/uploads/`
  - Redis: `/mnt/data/redis/`
  - Outline: `/mnt/data/outline/`
