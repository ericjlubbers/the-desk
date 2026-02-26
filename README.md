# The Desk

Self-hosted [Outline](https://getoutline.com) knowledge base for The Colorado Sun.

**URL:** https://desk.coloradosun.com

## Architecture

- **Compute:** Google Compute Engine (e2-small VM)
- **Containers:** Docker Compose (Outline, PostgreSQL, Redis, MinIO, Homarr)
- **Storage:** Persistent SSD with daily snapshots
- **Auth:** Google Workspace OAuth (coloradosun.com only)
- **SSL:** Google-managed certificate via HTTPS load balancer

## Quick Reference

```bash
# SSH into VM
gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap

# Access Homarr dashboard (run locally, then open http://localhost:7575)
gcloud compute start-iap-tunnel the-desk-vm 7575 --local-host-port=localhost:7575 --zone=us-central1-a

# View container logs
gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap -- "cd /opt/the-desk && docker compose logs -f outline"

# Restart services
gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap -- "cd /opt/the-desk && docker compose restart"
```

## Initial Setup

### Prerequisites

1. [Google Cloud SDK](https://cloud.google.com/sdk/docs/install) installed
2. [Terraform](https://terraform.io/downloads) >= 1.5.0 installed
3. GCP project with billing enabled
4. Owner or Editor access to the GCP project

### Step 1: Configure GCP Authentication

```bash
# Login to GCP
gcloud auth login
gcloud auth application-default login

# Set your project
gcloud config set project YOUR_PROJECT_ID
```

### Step 2: Deploy Infrastructure

```bash
cd terraform

# Copy and edit variables
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your values

# Initialize Terraform
terraform init

# Preview changes
terraform plan

# Deploy (takes ~5 minutes)
terraform apply
```

### Step 3: Configure DNS

After `terraform apply`, you'll see the load balancer IP address. Create a DNS A record:

| Type | Name | Value |
|------|------|-------|
| A | desk | (IP from terraform output) |

Wait for DNS propagation (usually 5-15 minutes).

### Step 4: Create Google OAuth Credentials

1. Go to [Google Cloud Console > APIs & Services > Credentials](https://console.cloud.google.com/apis/credentials)

2. Click **Create Credentials** > **OAuth client ID**

3. Configure the OAuth consent screen (if not already done):
   - User Type: **Internal** (required for Workspace)
   - App name: The Desk
   - Authorized domains: coloradosun.com

4. Create OAuth 2.0 Client ID:
   - Application type: **Web application**
   - Name: The Desk
   - Authorized redirect URIs: `https://desk.coloradosun.com/auth/google.callback`

5. Copy the **Client ID** and **Client Secret**

### Step 5: Store OAuth Credentials

```bash
# Store Client ID
echo -n "YOUR_CLIENT_ID" | gcloud secrets versions add the-desk-google-client-id --data-file=-

# Store Client Secret
echo -n "YOUR_CLIENT_SECRET" | gcloud secrets versions add the-desk-google-client-secret --data-file=-

# Restart VM to pick up new secrets
gcloud compute instances reset the-desk-vm --zone=us-central1-a
```

### Step 6: Verify Deployment

1. Wait 2-3 minutes for the VM to restart and services to start
2. Visit https://desk.coloradosun.com
3. Click "Continue with Google" to sign in

## Maintenance

### Update Outline

```bash
# SSH into VM
gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap

# Pull latest image and restart
cd /opt/the-desk
docker compose pull outline
docker compose up -d outline
```

### View Logs

```bash
# All services
docker compose logs -f

# Specific service
docker compose logs -f outline
docker compose logs -f postgres
```

### Manual Backup

```bash
# Create snapshot of data disk
gcloud compute disks snapshot the-desk-data \
  --zone=us-central1-a \
  --snapshot-names="the-desk-manual-$(date +%Y%m%d-%H%M%S)"
```

### Restore from Backup

```bash
# List available snapshots
gcloud compute snapshots list --filter="name~the-desk"

# Create disk from snapshot
gcloud compute disks create the-desk-data-restored \
  --zone=us-central1-a \
  --source-snapshot=SNAPSHOT_NAME

# Detach old disk and attach new one (requires VM stop)
```

## Adding Additional Admins

To give another person SSH and admin access:

1. Add their email to `admin_emails` in `terraform.tfvars`:
   ```hcl
   admin_emails = ["admin1@coloradosun.com", "admin2@coloradosun.com"]
   ```

2. Run `terraform apply`

3. Have them install the [Google Cloud SDK](https://cloud.google.com/sdk/docs/install) and run:
   ```bash
   gcloud auth login
   ```

## Troubleshooting

### SSL Certificate Not Provisioning

Certificates can take up to 24 hours. Check status:
```bash
gcloud compute ssl-certificates describe the-desk-ssl-cert --global
```

Ensure DNS is pointing to the correct IP and has propagated.

### OAuth "Cannot create account using personal gmail address"

This error means you're trying to sign in with a personal Gmail account. Outline only allows Google Workspace accounts from your domain.

### Services Not Starting

Check the startup script log:
```bash
gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap -- "sudo cat /var/log/the-desk-setup.log"
```

Check container status:
```bash
gcloud compute ssh the-desk-vm --zone=us-central1-a --tunnel-through-iap -- "cd /opt/the-desk && docker compose ps"
```

### Database Connection Issues

Check PostgreSQL logs:
```bash
docker compose logs postgres
```

Verify database is healthy:
```bash
docker compose exec postgres pg_isready -U outline
```

## Cost

| Resource | Monthly Cost |
|----------|--------------|
| e2-small VM | ~$13 |
| 20GB SSD | ~$3 |
| Load balancer | ~$18 |
| Cloud DNS | ~$0.50 |
| Snapshots | ~$1 |
| **Total** | **~$35-40** |

## Security

- VM has no public IP (load balancer only)
- SSH access via IAP only (no SSH keys)
- All secrets stored in Secret Manager
- Google OAuth restricted to Workspace domain
- Daily automatic backups
- HTTPS enforced

## Files

```
the-desk/
├── README.md                    # This file
├── .gitignore                   # Git ignore rules
├── terraform/
│   ├── main.tf                  # GCP resources
│   ├── variables.tf             # Configuration variables
│   ├── outputs.tf               # Output values
│   ├── versions.tf              # Provider versions
│   ├── startup-script.sh        # VM initialization script
│   └── terraform.tfvars.example # Example variables file
└── docs/
    └── architecture.md          # Architecture documentation
```

## Support

For issues with The Desk infrastructure, contact the admin or open an issue in this repository.

For Outline application issues, see [Outline Documentation](https://docs.getoutline.com).
