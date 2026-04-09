#!/bin/bash
# =============================================================================
# THE DESK - VM Startup Script
# =============================================================================
# This script runs on first boot and subsequent reboots.
# It installs Docker, fetches secrets, and starts all services.
#
# IMPORTANT: This script regenerates .env and docker-compose.yml on every boot.
# Do NOT edit those files directly on the VM — changes will be overwritten.
# Make all config changes here, then run `terraform apply`.
# =============================================================================

set -e

INSTALL_DIR="/opt/the-desk"
DATA_DIR="/mnt/data"
LOG_FILE="/var/log/the-desk-setup.log"

# -----------------------------------------------------------------------------
# Outline image version
# -----------------------------------------------------------------------------
# Pin this to a specific version tag after verifying the current running version:
#   desk-cmd "sudo docker inspect outline --format '{{.Config.Image}}'"
# Using :latest risks auto-pulling breaking DB migrations on reboot (Feb 2026 incident).
# To upgrade: edit this tag, run terraform apply, then run desk-update on the VM.
# Available tags: https://hub.docker.com/r/outlinewiki/outline/tags
OUTLINE_IMAGE="docker.getoutline.com/outlinewiki/outline:1.6.1"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

log "Starting The Desk setup..."

# -----------------------------------------------------------------------------
# Mount Data Disk
# -----------------------------------------------------------------------------

if ! mountpoint -q "$DATA_DIR"; then
    log "Mounting data disk..."

    # Find the data disk (sdb is typical for attached disks)
    DATA_DISK="/dev/sdb"

    # Format if not already formatted
    if ! blkid "$DATA_DISK" | grep -q ext4; then
        log "Formatting data disk..."
        mkfs.ext4 -F "$DATA_DISK"
    fi

    # Create mount point and mount
    mkdir -p "$DATA_DIR"
    mount "$DATA_DISK" "$DATA_DIR"

    # Add to fstab for persistence
    if ! grep -q "$DATA_DIR" /etc/fstab; then
        echo "$DATA_DISK $DATA_DIR ext4 defaults,nofail 0 2" >> /etc/fstab
    fi

    log "Data disk mounted at $DATA_DIR"
fi

# Create data directories
mkdir -p "$DATA_DIR/postgres"
mkdir -p "$DATA_DIR/redis"
mkdir -p "$DATA_DIR/minio"
mkdir -p "$DATA_DIR/outline"
mkdir -p "$DATA_DIR/outline/uploads"

# Outline local file storage runs as UID 1000 inside the container.
# Pre-creating the uploads subdirectory here ensures it has correct ownership
# even after a container recreate (which would otherwise create it as root).
chown -R 1000:1000 "$DATA_DIR/outline"

# -----------------------------------------------------------------------------
# Install Docker
# -----------------------------------------------------------------------------

if ! command -v docker &> /dev/null; then
    log "Installing Docker..."

    apt-get update
    apt-get install -y ca-certificates curl gnupg

    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg

    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

    systemctl enable docker
    systemctl start docker

    log "Docker installed successfully"
fi

# -----------------------------------------------------------------------------
# Fetch Secrets from Secret Manager
# -----------------------------------------------------------------------------

log "Fetching secrets from Secret Manager..."

# Get project ID from metadata
PROJECT_ID=$(curl -s -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/project/project-id)
DOMAIN=$(curl -s -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/instance/attributes/domain)

# Fetch a required secret — exits loudly if empty so .env is never written with blank credentials
get_secret() {
    local secret_name="$1"
    local value
    value=$(gcloud secrets versions access latest --secret="$secret_name" --project="$PROJECT_ID" 2>/dev/null || echo "")
    if [ -z "$value" ]; then
        log "ERROR: Secret '$secret_name' is empty or inaccessible. Aborting .env generation."
        exit 1
    fi
    echo "$value"
}

# OAuth secrets are optional at initial deploy (placeholder values are acceptable)
get_secret_optional() {
    gcloud secrets versions access latest --secret="$1" --project="$PROJECT_ID" 2>/dev/null || echo ""
}

POSTGRES_PASSWORD=$(get_secret "the-desk-postgres-password")
MINIO_SECRET_KEY=$(get_secret "the-desk-minio-secret-key")
OUTLINE_SECRET_KEY=$(get_secret "the-desk-outline-secret-key")
OUTLINE_UTILS_SECRET=$(get_secret "the-desk-outline-utils-secret")
GOOGLE_CLIENT_ID=$(get_secret_optional "the-desk-google-client-id")
GOOGLE_CLIENT_SECRET=$(get_secret_optional "the-desk-google-client-secret")
SLACK_CLIENT_ID=$(get_secret_optional "the-desk-slack-key")
SLACK_CLIENT_SECRET=$(get_secret_optional "the-desk-slack-secret")
SLACK_VERIFICATION_TOKEN=$(get_secret_optional "the-desk-slack-verification-token")
SLACK_APP_ID=$(get_secret_optional "the-desk-slack-app-id")

# -----------------------------------------------------------------------------
# Create Docker Compose Configuration
# -----------------------------------------------------------------------------

log "Creating Docker Compose configuration..."

mkdir -p "$INSTALL_DIR"

# Use a sed placeholder for OUTLINE_IMAGE since the HEREDOC is single-quoted
# (single-quoting prevents variable expansion inside the compose definition)
cat > "$INSTALL_DIR/docker-compose.yml" << 'DOCKER_COMPOSE_EOF'
services:
  outline:
    image: OUTLINE_IMAGE_PLACEHOLDER
    container_name: outline
    restart: unless-stopped
    env_file: .env
    ports:
      - "3000:3000"
    volumes:
      - ${DATA_DIR}/outline:/var/lib/outline/data
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
      minio:
        condition: service_healthy
    networks:
      - the-desk

  postgres:
    image: postgres:16-alpine
    container_name: postgres
    restart: unless-stopped
    environment:
      POSTGRES_USER: outline
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: outline
    volumes:
      - ${DATA_DIR}/postgres:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "outline", "-d", "outline"]
      interval: 10s
      timeout: 5s
      retries: 5
    networks:
      - the-desk

  redis:
    image: redis:7-alpine
    container_name: redis
    restart: unless-stopped
    volumes:
      - ${DATA_DIR}/redis:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 5
    networks:
      - the-desk

  minio:
    image: minio/minio:latest
    container_name: minio
    restart: unless-stopped
    command: server /data --console-address ":9001"
    environment:
      MINIO_ROOT_USER: outline
      MINIO_ROOT_PASSWORD: ${MINIO_SECRET_KEY}
    volumes:
      - ${DATA_DIR}/minio:/data
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:9000/minio/health/live"]
      interval: 15s
      timeout: 10s
      retries: 5
    networks:
      - the-desk

  # One-time bucket creation — runs once on first deploy and exits
  minio-init:
    image: minio/mc:latest
    container_name: minio-init
    restart: "no"
    depends_on:
      minio:
        condition: service_healthy
    entrypoint: >
      /bin/sh -c "
      mc alias set minio http://minio:9000 outline ${MINIO_SECRET_KEY};
      mc mb minio/outline-data --ignore-existing;
      mc anonymous set none minio/outline-data;
      exit 0;
      "
    networks:
      - the-desk

networks:
  the-desk:
    driver: bridge
DOCKER_COMPOSE_EOF

# Substitute image tags (done outside HEREDOC to allow variable expansion)
sed -i "s|OUTLINE_IMAGE_PLACEHOLDER|${OUTLINE_IMAGE}|g" "$INSTALL_DIR/docker-compose.yml"

# -----------------------------------------------------------------------------
# Create Environment File
# -----------------------------------------------------------------------------

log "Creating environment file..."

cat > "$INSTALL_DIR/.env" << ENV_EOF
# Data directory
DATA_DIR=${DATA_DIR}

# Database
POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
DATABASE_URL=postgres://outline:${POSTGRES_PASSWORD}@postgres:5432/outline
DATABASE_CONNECTION_POOL_MIN=1
DATABASE_CONNECTION_POOL_MAX=10
PGSSLMODE=disable

# Redis
REDIS_URL=redis://redis:6379

# File storage
# Using local storage so uploads go to /var/lib/outline/data inside the container
# (mapped to ${DATA_DIR}/outline on the host). This avoids S3/MinIO presign complexity.
# To switch to MinIO S3, change FILE_STORAGE=s3 and ensure MinIO is reachable.
FILE_STORAGE=local
FILE_STORAGE_LOCAL_ROOT_DIR=/var/lib/outline/data
FILE_STORAGE_UPLOAD_MAX_SIZE=26214400

# MinIO / S3 credentials — kept here so MinIO is still used for historical file recovery
# and in case FILE_STORAGE is switched back to s3 in the future.
MINIO_SECRET_KEY=${MINIO_SECRET_KEY}
AWS_ACCESS_KEY_ID=outline
AWS_SECRET_ACCESS_KEY=${MINIO_SECRET_KEY}
AWS_REGION=us-east-1
AWS_S3_UPLOAD_BUCKET_URL=http://minio:9000
AWS_S3_UPLOAD_BUCKET_NAME=outline-data
AWS_S3_FORCE_PATH_STYLE=true
AWS_S3_ACL=private

# Outline
SECRET_KEY=${OUTLINE_SECRET_KEY}
UTILS_SECRET=${OUTLINE_UTILS_SECRET}
URL=https://${DOMAIN}
PORT=3000
FORCE_HTTPS=true
ENABLE_UPDATES=false
WEB_CONCURRENCY=2

# Google OAuth
GOOGLE_CLIENT_ID=${GOOGLE_CLIENT_ID}
GOOGLE_CLIENT_SECRET=${GOOGLE_CLIENT_SECRET}

# Slack integration
SLACK_CLIENT_ID=${SLACK_CLIENT_ID}
SLACK_CLIENT_SECRET=${SLACK_CLIENT_SECRET}
SLACK_VERIFICATION_TOKEN=${SLACK_VERIFICATION_TOKEN}
SLACK_APP_ID=${SLACK_APP_ID}

# Optional features
COLLABORATION_URL=
DEFAULT_LANGUAGE=en_US
RATE_LIMITER_ENABLED=true
RATE_LIMITER_REQUESTS=5000
RATE_LIMITER_DURATION_WINDOW=60
ENV_EOF

# -----------------------------------------------------------------------------
# Start Services
# -----------------------------------------------------------------------------

log "Starting services..."

cd "$INSTALL_DIR"

# Only pull images on first boot (when docker-compose.yml was just created fresh).
# Skipping pull on reboots prevents auto-upgrading pinned images unexpectedly.
# To manually update images, run: desk-update (for Outline) or desk-restart-all.
if [ ! -f "$INSTALL_DIR/.initial-pull-done" ]; then
    log "First boot — pulling container images..."
    docker compose pull
    touch "$INSTALL_DIR/.initial-pull-done"
else
    log "Not first boot — skipping image pull to preserve pinned versions."
fi

docker compose up -d

log "Services started. Waiting for health checks..."
sleep 30

# Show service status
docker compose ps

log "The Desk setup complete!"
log "Access Outline at https://${DOMAIN}"
