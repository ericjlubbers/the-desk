# The Desk — Architecture Document

**Project:** Self-hosted Outline knowledge base for The Colorado Sun  
**Domain:** desk.coloradosun.com  
**Date:** January 2026

---

## Overview

The Desk is a self-hosted instance of [Outline](https://getoutline.com), an open-source knowledge base and wiki. It will serve approximately 50 users (12 editors, ~38 viewers) and be accessible only via Google Workspace authentication.

---

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────────┐
│                        Google Cloud Platform                        │
│  ┌───────────────────────────────────────────────────────────────┐  │
│  │                    VPC: the-desk-network                      │  │
│  │                                                               │  │
│  │  ┌─────────────┐    ┌─────────────────────────────────────┐   │  │
│  │  │   Cloud     │    │      Compute Engine VM              │   │  │
│  │  │   Load      │───▶│      (e2-small)                     │   │  │
│  │  │   Balancer  │    │  ┌─────────────────────────────┐    │   │  │
│  │  │   (HTTPS)   │    │  │    Docker Compose           │    │   │  │
│  │  └─────────────┘    │  │  ┌───────┐ ┌─────┐ ┌─────┐  │    │   │  │
│  │        │            │  │  │Outline│ │Redis│ │MinIO│  │    │   │  │
│  │        │            │  │  │ :3000 │ │:6379│ │:9000│  │    │   │  │
│  │        │            │  │  └───────┘ └─────┘ └─────┘  │    │   │  │
│  │        │            │  │  ┌────────┐ ┌─────────────┐  │    │   │  │
│  │        │            │  │  │Postgres│ │   Homarr    │  │    │   │  │
│  │        │            │  │  │ :5432  │ │ :7575 (IAP) │  │    │   │  │
│  │        │            │  │  └────────┘ └─────────────┘  │    │   │  │
│  │        │            │  └─────────────────────────────┘    │   │  │
│  │        │            │           │                         │   │  │
│  │        │            │           ▼                         │   │  │
│  │        │            │  ┌─────────────────────────────┐    │   │  │
│  │        │            │  │  Persistent Disk (SSD)      │    │   │  │
│  │        │            │  │  - PostgreSQL data          │    │   │  │
│  │        │            │  │  - MinIO storage (5GB+)     │    │   │  │
│  │        │            │  │  - Redis data               │    │   │  │
│  │        │            │  │  - Homarr config            │    │   │  │
│  │        │            │  └─────────────────────────────┘    │   │  │
│  │        │            └─────────────────────────────────────┘   │  │
│  │        │                          ▲                           │  │
│  │        │                          │ IAP Tunnel (SSH + :7575)  │  │
│  │        │                          │                           │  │
│  │        ▼                    ┌─────┴─────┐                     │  │
│  │  ┌─────────────┐            │   Admin   │                     │  │
│  │  │ Cloud DNS   │            │  Workstation                    │  │
│  │  └─────────────┘            └───────────┘                     │  │
│  │        │                                                      │  │
│  │  ┌─────────────┐                                              │  │
│  │  │  Cloud      │──── Uptime checks ────▶ desk.coloradosun.com │  │
│  │  │  Monitoring │                                              │  │
│  │  │  + Alerts   │                                              │  │
│  │  └─────────────┘                                              │  │
│  └───────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────┘
                                    │
                                    ▼
                    ┌───────────────────────────────┐
                    │   Google Workspace OAuth      │
                    │   (coloradosun.com domain)    │
                    └───────────────────────────────┘
```

---

## Monitoring

### Cloud Monitoring Uptime Checks

| Check | Target | Frequency | Alert |
|-------|--------|-----------|-------|
| HTTPS availability | https://desk.coloradosun.com | 1 minute | Email on 2 consecutive failures |
| SSL certificate expiry | desk.coloradosun.com:443 | Daily | Email 30 days before expiry |

### Homarr Dashboard

Homarr provides a visual dashboard for managing The Desk's services. Access is restricted to admins via IAP tunnel.

**To access Homarr:**
```bash
# Start IAP tunnel to Homarr port
gcloud compute start-iap-tunnel the-desk-vm 7575 --local-host-port=localhost:7575

# Then open http://localhost:7575 in your browser
```

**Dashboard features:**
- Service status overview (Outline, PostgreSQL, Redis, MinIO)
- Quick links to Outline admin, MinIO console
- System resource monitoring (CPU, memory, disk)
- Expandable with additional self-hosted services

---

## Components

### 1. Compute Engine VM

| Setting | Value | Notes |
|---------|-------|-------|
| Machine type | e2-small | 2 vCPU, 2GB RAM — sufficient for ~50 users |
| OS | Ubuntu 24.04 LTS | Long-term support |
| Boot disk | 10GB standard | OS only |
| Data disk | 20GB SSD | PostgreSQL, MinIO, Redis data |
| Region | us-central1-a | Low latency for Colorado users |

**Why a VM instead of Cloud Run?**  
Your requirement for containerized databases (PostgreSQL, Redis, MinIO) makes a single VM with Docker Compose simpler and more cost-effective than orchestrating multiple Cloud Run services with persistent storage.

### 2. Containerized Services (Docker Compose)

| Service | Image | Port | Purpose |
|---------|-------|------|---------|
| Outline | `docker.getoutline.com/outlinewiki/outline:latest` | 3000 | Knowledge base application |
| PostgreSQL | `postgres:16-alpine` | 5432 | Primary database |
| Redis | `redis:7-alpine` | 6379 | Caching and sessions |
| MinIO | `minio/minio:latest` | 9000 | S3-compatible object storage |
| Homarr | `ghcr.io/homarr-labs/homarr:latest` | 7575 | Dashboard for managing services |

All containers communicate via an internal Docker network. Outline (port 3000) is publicly accessible via the load balancer. Homarr (port 7575) is accessible only via IAP tunnel for admin use.

### 3. Networking & Security

| Component | Configuration |
|-----------|---------------|
| VPC | Custom VPC with single subnet |
| Firewall | Allow only ports 80/443 from internet; SSH from IAP only |
| Load Balancer | HTTPS with managed SSL certificate for desk.coloradosun.com |
| Cloud DNS | A record pointing to load balancer IP |

**No public IP on VM** — all access goes through the load balancer. SSH access via Identity-Aware Proxy (IAP) only.

### 4. Authentication

| Provider | Configuration |
|----------|---------------|
| Google OAuth | Primary authentication via Google Workspace |
| Domain restriction | Only @coloradosun.com accounts can sign in |

Google OAuth requires:
- OAuth consent screen configured as "Internal" (Workspace only)
- OAuth 2.0 Client ID credentials
- Authorized redirect URI: `https://desk.coloradosun.com/auth/google.callback`

### 5. Storage

| Data | Location | Backup |
|------|----------|--------|
| PostgreSQL | `/var/lib/postgresql/data` on SSD | Daily snapshots |
| MinIO (files) | `/data/minio` on SSD | Included in snapshots |
| Redis | `/data/redis` on SSD | Included in snapshots |

**Expansion path:** If storage needs grow beyond 5GB, the persistent disk can be resized without downtime.

---

## Repository Structure

```
the-desk/
├── README.md                    # Setup and deployment guide
├── .gitignore                   # Excludes secrets and state files
├── terraform/
│   ├── main.tf                  # GCP resources
│   ├── variables.tf             # Configurable parameters
│   ├── outputs.tf               # Deployment outputs
│   ├── versions.tf              # Provider versions
│   └── terraform.tfvars.example # Example variables (no secrets)
├── docker/
│   ├── docker-compose.yml       # Service definitions
│   └── .env.example             # Environment template (no secrets)
└── scripts/
    ├── setup.sh                 # Initial VM setup
    ├── backup.sh                # Manual backup script
    └── update.sh                # Update Outline version
```

**Security notes:**
- `terraform.tfvars` (contains project ID) is gitignored
- `.env` (contains secrets) is gitignored
- All secrets stored in Google Secret Manager
- GitHub repo contains only code and templates

---

## Deployment Flow

```
1. Admin runs `terraform apply`
   └── Creates: VPC, firewall, VM, disk, load balancer, DNS, secrets

2. VM startup script:
   └── Installs Docker
   └── Pulls secrets from Secret Manager
   └── Generates .env file
   └── Runs docker-compose up

3. Admin configures Google OAuth:
   └── Creates OAuth credentials in Google Cloud Console
   └── Stores client ID/secret in Secret Manager
   └── Reruns setup to apply credentials

4. DNS propagates:
   └── desk.coloradosun.com resolves to load balancer
   └── SSL certificate auto-provisioned
```

---

## Updates & Maintenance

### Updating Outline

```bash
# SSH to VM via IAP
gcloud compute ssh the-desk-vm --tunnel-through-iap

# Pull latest image and restart
cd /opt/the-desk
docker compose pull outline
docker compose up -d outline
```

### Infrastructure Changes

```bash
# From admin's local machine
cd the-desk/terraform
git pull
terraform plan    # Review changes
terraform apply   # Apply changes
git add -A && git commit -m "Description" && git push
```

### Backups

- **Automatic:** Daily disk snapshots retained for 7 days
- **Manual:** `scripts/backup.sh` creates on-demand snapshot
- **Restore:** Create new disk from snapshot, attach to VM

---

## Cost Estimate

| Resource | Monthly Cost |
|----------|--------------|
| e2-small VM (730 hrs) | ~$13 |
| 20GB SSD persistent disk | ~$3 |
| Load balancer + data | ~$18 |
| Cloud DNS | ~$0.50 |
| Snapshots (7 days) | ~$1 |
| Uptime monitoring | ~$0 (free tier) |
| **Total** | **~$35-40/month** |

*Note: GCP offers $300 free credits for new accounts and nonprofit discounts via Google for Nonprofits.*

---

## Security Checklist

- [ ] VM has no public IP (load balancer only)
- [ ] SSH only via IAP (no SSH keys in metadata)
- [ ] Firewall allows only 80/443 inbound
- [ ] All secrets in Secret Manager (not in code)
- [ ] Google OAuth restricted to Workspace domain
- [ ] HTTPS enforced (HTTP redirects to HTTPS)
- [ ] Daily backups enabled
- [ ] Container images from official sources only

---

## Next Steps

Once you approve this architecture:

1. **Step 2:** Create the Terraform configuration files
2. **Step 3:** Create the Docker Compose configuration
3. **Step 4:** Write the setup scripts
4. **Step 5:** Document the Google OAuth setup process
5. **Step 6:** Test deployment and create the GitHub repository

---

## Confirmed Decisions

| Decision | Choice |
|----------|--------|
| Region | us-central1 (Iowa) |
| Backup retention | 7 days of daily snapshots |
| Monitoring | Cloud Monitoring uptime checks + Homarr dashboard |
| Admin access | Single admin (with documented process to add others)
