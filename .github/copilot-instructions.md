# The Desk — Copilot Instructions

## Project Overview

**The Desk** is a self-hosted [Outline](https://getoutline.com) knowledge base for **The Colorado Sun** (~50 users: 12 editors, ~38 viewers). It lives at `https://desk.coloradosun.com` and is restricted to `@coloradosun.com` Google Workspace accounts via OAuth.

**GCP Project:** `the-desk-484516`
**VM:** `the-desk-vm` (zone: `us-central1-a`)
**Admin contact:** `eric@coloradosun.com`

---

## Architecture

All services run in **Docker Compose on a single GCP e2-small VM**. There is no public VM IP — all traffic routes through a GCP HTTPS load balancer. SSH access uses Identity-Aware Proxy (IAP) tunnels only.

### Containers

| Container  | Image                                            | Purpose                     |
|------------|--------------------------------------------------|-----------------------------|
| `outline`  | `docker.getoutline.com/outlinewiki/outline:latest` | Wiki application (port 3000)|
| `postgres` | `postgres:16-alpine`                             | Primary database (port 5432)|
| `redis`    | `redis:7-alpine`                                 | Sessions/cache (port 6379)  |
| `minio`    | `minio/minio:latest`                             | S3-compatible file storage (port 9000) |
| `minio-init` | `minio/mc:latest`                              | One-time bucket creation    |

### Data Paths (on VM's `/mnt/data` SSD)

```
/mnt/data/
├── postgres/         # PostgreSQL data
├── minio/            # MinIO object storage
│   └── outline-data/
│       └── uploads/  # All Outline file uploads
├── redis/            # Redis data
└── outline/          # Outline local data volume
```

### Networking

- VM has **no public IP**. External traffic → GCP Load Balancer (HTTPS/443) → VM port 3000
- SSH via: `gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap --project=the-desk-484516`
- All secrets are in **GCP Secret Manager** — never stored in the repo

---

## Repository Structure

```
the-desk/
├── .github/
│   └── copilot-instructions.md   # This file
├── terraform/
│   ├── main.tf                   # All GCP resources
│   ├── variables.tf              # Configurable parameters
│   ├── outputs.tf                # Post-deploy instructions
│   ├── versions.tf               # Provider versions (Terraform >= 1.5)
│   ├── startup-script.sh         # *** VM init script — source of truth for .env ***
│   ├── terraform.tfvars          # Live values (gitignored — contains project ID)
│   └── terraform.tfvars.example  # Template (safe to commit)
├── scripts/
│   └── minio-recovery.sh         # Recover MinIO files from GCP disk snapshots
├── docs/
│   └── architecture.md           # Architecture diagram and component details
├── desk-shortcuts.sh             # Local shell aliases/functions for managing the VM
├── OUTLINE_RECOVERY.md           # Incident log and recovery runbook (Feb 2026)
└── README.md                     # Setup and deployment guide
```

---

## Critical Operational Fact: `.env` Is Regenerated on Every VM Boot

**`terraform/startup-script.sh` runs on every VM start/reboot.** It:
1. Fetches all secrets from GCP Secret Manager
2. **Overwrites `/opt/the-desk/.env` from scratch**
3. **Overwrites `/opt/the-desk/docker-compose.yml` from scratch**
4. Runs `docker compose up -d`

**Consequence: Any manual edits to `.env` or `docker-compose.yml` on the VM are wiped on the next reboot.**

To make a config change stick permanently:
1. Edit `terraform/startup-script.sh` in this repo
2. Run `terraform apply` to push the new script to the VM
3. Reboot the VM (or restart containers manually with the updated .env)

To make a **temporary** change that only lasts until the next reboot:
- SSH in and edit `/opt/the-desk/.env` directly
- Run `sudo docker compose up -d` or `desk-restart` to apply

---

## Outline Environment Variables (Key Ones)

These are generated into `/opt/the-desk/.env` by `startup-script.sh`:

| Variable | Value | Notes |
|---|---|---|
| `DATABASE_URL` | `postgres://outline:***@postgres:5432/outline` | Internal Docker network |
| `REDIS_URL` | `redis://redis:6379` | Internal Docker network |
| `FILE_STORAGE` | `local` | Explicitly set; avoids S3/MinIO presign issues |
| `AWS_ACCESS_KEY_ID` | `outline` | MinIO root user |
| `AWS_SECRET_ACCESS_KEY` | from Secret Manager | MinIO root password |
| `AWS_REGION` | `us-east-1` | Required even for MinIO |
| `AWS_S3_UPLOAD_BUCKET_URL` | `http://minio:9000` | Internal Docker endpoint |
| `AWS_S3_UPLOAD_BUCKET_NAME` | `outline-data` | Created by `minio-init` |
| `AWS_S3_FORCE_PATH_STYLE` | `true` | Required for MinIO |
| `AWS_S3_ACL` | `private` | |
| `SECRET_KEY` | 64-char hex from Secret Manager | Must be stable — changing it logs everyone out and requires running `reset-encrypted-data.js` |
| `URL` | `https://desk.coloradosun.com` | |
| `GOOGLE_CLIENT_ID/SECRET` | from Secret Manager | OAuth |

**Important version note:** After the Feb 2026 incidents, the VM runs a newer Outline image that requires a **64-char hex `SECRET_KEY`**. If the SECRET_KEY ever changes, you must run `reset-encrypted-data.js` inside the Outline container to regenerate user JWT secrets.

---

## Known Incident History

### Feb 17, 2026 — Boot disk full + DB migrations

See `OUTLINE_RECOVERY.md` for full details. Summary:

1. Boot disk filled (10GB) → expanded to 20GB → VM rebooted
2. Docker auto-pulled `:latest` → ran irreversible DB migrations
3. Multiple snapshot restores during recovery damaged MinIO data
4. Fixed via `reset-encrypted-data.js` to regenerate user JWT secrets
5. **Result:** 25 DB attachments but only 6 MinIO files (19 files missing)
6. `scripts/minio-recovery.sh` was written to recover missing files from GCP snapshots

### Feb 23, 2026 — Disk restore broke uploads

1. Data disk restored from Feb 17 snapshot → disk renamed to `the-desk-data-restored`
2. VM stop/start during restore ran the startup script, which regenerated `.env` from scratch
3. The VM's startup script metadata was outdated — didn't have `FILE_STORAGE=local`
4. Result: uploads failed with HTTP 500, site icons missing
5. **Fix:**
   - Updated VM metadata directly via `gcloud compute instances add-metadata` (avoids terraform disk issue)
   - Manually added `FILE_STORAGE=local` to live `.env` and restarted Outline
   - Fixed terraform state by removing old disk and importing new disk name
   - Added `ignore_changes = [name]` to disk resource in `main.tf` to prevent future issues

### MinIO Recovery Snapshots (available as of Feb 17, 2026)

| Suffix | Date | Recommendation |
|---|---|---|
| `w23pfuv9` | Feb 11 | Start here — oldest, most complete |
| `p67snmgk` | Feb 12 | |
| `wgn0olvy` | Feb 13 | |
| `opucvq2j` | Feb 14 | |
| `03egepcr` | Feb 15 | |
| `nw5c8qbn` | Feb 16 | |
| `lrqktis3` | Feb 17 | After incident — fewest files |

### Feb 25, 2026 — SECRET_KEY format + simplification

1. Site returned 502 — Outline container crash-looping
2. Root cause: `SECRET_KEY` was 32-char but Outline now requires 64-char hex
3. Updated SECRET_KEY to 64-char hex in Secret Manager
4. Ran `reset-encrypted-data.js` to regenerate user JWT secrets with new key
5. **Simplified VM:** Removed Grist and Homarr from `startup-script.sh`
6. Added `PGSSLMODE=disable` to fix Postgres SSL error
7. **Result:** VM now runs only Outline + supporting services (postgres, redis, minio)

---

## Upload Issue (Fixed in startup-script.sh — Feb 2026)

**Symptom:** HTTP 500 on file/logo uploads. Log showed `Error: Region is missing` from `@smithy/config-resolver` inside the Outline S3 client.

**Root cause:** `FILE_STORAGE` was never explicitly set in `.env`, so Outline defaulted to `s3` mode and tried to generate AWS presigned URLs against MinIO. A previous manual fix added `FILE_STORAGE=local` to the live `.env`, but this was wiped on the next VM reboot because the startup script regenerates `.env` from scratch every boot and the line wasn't in the script.

**Fix applied:** `FILE_STORAGE=local` and `FILE_STORAGE_LOCAL_ROOT_DIR=/var/lib/outline/data` are now in `startup-script.sh` so they survive reboots. Files are stored in `/mnt/data/outline` on the host. The MinIO S3 credentials remain in `.env` for historical file recovery purposes.

---

## Local Management Shortcuts (`desk-shortcuts.sh`)

Source this file in your shell to get these aliases. All commands operate on the live VM via IAP.

```bash
# Access
desk-ssh              # SSH into VM
desk-cmd "..."        # Run any command on the VM

# Services
desk-start            # Start Outline
desk-stop             # Stop Outline
desk-restart          # Restart Outline (outline container only)
desk-restart-all      # Restart all containers
desk-restart-docker   # Nuclear: restart Docker itself + all containers

# Logs & Status
desk-logs             # Last 50 Outline log lines
desk-logs-live        # Follow Outline logs (Ctrl+C to exit)
desk-logs-all         # Last 30 lines from all containers
desk-status           # docker compose ps
desk-health           # HTTP health check (expects 200)
desk-disk             # Check /mnt/data disk usage

# Config
desk-config           # Print live .env (contains secrets — don't share output)
desk-config-edit      # Edit live .env via nano (changes are NOT persistent across reboots)

# Backups
desk-backup           # Create manual GCP disk snapshot
desk-backups          # List recent snapshots

# Updates
desk-update           # Pull latest Outline image and restart

# Troubleshooting
desk-fix-perms        # chmod -R 777 /mnt/data/outline (filesystem permissions only)

# MinIO Recovery
desk-minio-snapshots  # List available snapshots
desk-minio-list <suffix>    # List files in snapshot vs live
desk-minio-dryrun <suffix>  # Show what would be copied
desk-minio-recover <suffix> # Copy missing files from snapshot
desk-minio-cleanup          # Delete temp recovery disk (always run after recovery)
desk-minio-verify           # Compare DB attachment count vs MinIO file count
desk-minio-ls               # List current live MinIO files
desk-minio-dbcheck          # List attachment records in PostgreSQL
```

---

## Making Infrastructure Changes

**Workflow for any change that needs to survive reboots:**

```bash
# 1. Edit the relevant file
#    - Config/env changes → terraform/startup-script.sh
#    - GCP resource changes → terraform/main.tf
#    - New variables → terraform/variables.tf

# 2. Preview
cd terraform
terraform plan

# 3. Apply
terraform apply

# 4. For startup-script.sh changes, restart the VM or manually apply on the VM
desk-restart-all   # if only .env/compose changes
# OR
gcloud compute instances reset the-desk-vm --zone=us-central1-a --project=the-desk-484516  # reboot
```

**Terraform state** is stored locally (`terraform.tfstate`). There is no remote backend configured yet — see the commented-out GCS backend in `terraform/versions.tf`.

### After a Disk Restore

When you restore a GCP disk from a snapshot (via console or `gcloud`), the disk gets a new name like `the-desk-data-restored`. This breaks terraform state. To fix:

```bash
cd terraform

# 1. Check what disk is actually attached
gcloud compute instances describe the-desk-vm --zone=us-central1-a --project=the-desk-484516 --format="value(disks.source)"

# 2. Remove old disk from state
terraform state rm google_compute_disk.data

# 3. Import the new disk name
terraform import google_compute_disk.data projects/the-desk-484516/zones/us-central1-a/disks/the-desk-data-restored

# 4. Verify (should show "No changes")
terraform plan
```

### Update Startup Script Without Terraform

If `terraform apply` would make dangerous changes (e.g., disk replacement), update the VM's startup script metadata directly:

```bash
gcloud compute instances add-metadata the-desk-vm \
  --zone=us-central1-a \
  --project=the-desk-484516 \
  --metadata-from-file=startup-script=terraform/startup-script.sh
```

This updates the startup script that runs on next boot, without touching other resources.

---

## Security Model

- VM has no public IP — only load balancer reaches port 3000
- SSH only via IAP (no SSH keys in VM metadata; uses OS Login)
- Firewall: only GCP health check IPs (130.211.0.0/22, 35.191.0.0/16) and IAP range (35.235.240.0/20) can reach the VM
- All secrets in GCP Secret Manager — nothing sensitive in the repo
- Google OAuth restricted to `@coloradosun.com` Workspace domain
- HTTPS enforced (HTTP redirects to HTTPS via load balancer URL map)

---

## Monitoring

- **GCP Cloud Monitoring uptime check:** `https://desk.coloradosun.com/_health` every 60s, alerts `eric@coloradosun.com` after 2 consecutive failures
- **Disk snapshots:** Daily at 4:00 AM UTC, 7-day retention

---

## Gotchas & Lessons Learned

1. **Never use `:latest` image tags in production** — the Feb 2026 incident was triggered by an auto-pull of `:latest` that ran irreversible DB migrations. Pin to a specific version using the `OUTLINE_IMAGE` variable at the top of `startup-script.sh`.
2. **The startup script regenerates `.env` on every boot** — edit the script, not the live file, or changes will be lost on next reboot.
3. **`desk-fix-perms` only fixes filesystem permissions** — it does not fix S3/MinIO connectivity errors. Don't use it for upload failures.
4. **MinIO bucket (`outline-data`) is created by `minio-init`** — if that container failed to run, the bucket won't exist. Check with `desk-cmd "sudo docker compose ps minio-init"`.
5. **`FILE_STORAGE=local` vs S3** — if you switch storage backends and have existing content, existing files won't be accessible via the new backend. Plan a migration.
6. **`SECRET_KEY` must be 64-char hex** in current Outline versions. Changing it invalidates all user sessions.
7. **Terraform state is local** — coordinate with the team before running `terraform apply` to avoid state conflicts.
8. **Image pulls are skipped after first boot** — the startup script creates a `.initial-pull-done` marker file. To force an image update, use `desk-update` for Outline only, or delete `.initial-pull-done` on the VM and reboot for a full re-pull.
9. **Disk restores rename the disk** — GCP creates `the-desk-data-restored` instead of `the-desk-data`. This breaks terraform state. See "After a Disk Restore" section above.
10. **VM stop/start runs the startup script** — stopping and starting a VM (as happens during disk swap) triggers the startup script, which regenerates `.env`. If the VM metadata has an outdated startup script, your manual `.env` fixes will be lost.
11. **Always verify `FILE_STORAGE` after incidents** — run `desk-cmd "sudo docker exec outline sh -c 'echo FILE_STORAGE=\$FILE_STORAGE'"` to confirm the container has the right setting. Empty = defaulting to S3 = uploads will fail.
