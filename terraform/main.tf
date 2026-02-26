# =============================================================================
# THE DESK - Main Terraform Configuration
# =============================================================================

# -----------------------------------------------------------------------------
# Random strings for secrets
# -----------------------------------------------------------------------------

resource "random_password" "postgres_password" {
  length  = 32
  special = false
}

resource "random_password" "minio_secret_key" {
  length  = 32
  special = false
}

resource "random_password" "outline_secret_key" {
  length  = 32
  special = false
}

resource "random_password" "outline_utils_secret" {
  length  = 32
  special = false
}

# -----------------------------------------------------------------------------
# Enable Required APIs
# -----------------------------------------------------------------------------

resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "secretmanager.googleapis.com",
    "iap.googleapis.com",
    "monitoring.googleapis.com",
    "dns.googleapis.com",
  ])
  
  service            = each.value
  disable_on_destroy = false
}

# Wait for APIs to fully propagate before creating dependent resources
resource "time_sleep" "wait_for_apis" {
  depends_on = [google_project_service.apis]
  
  create_duration = "60s"
}

# -----------------------------------------------------------------------------
# VPC Network
# -----------------------------------------------------------------------------

resource "google_compute_network" "main" {
  name                    = "${var.name_prefix}-network"
  auto_create_subnetworks = false
  
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_compute_subnetwork" "main" {
  name          = "${var.name_prefix}-subnet"
  ip_cidr_range = "10.0.0.0/24"
  region        = var.region
  network       = google_compute_network.main.id
  
  private_ip_google_access = true
}

# -----------------------------------------------------------------------------
# Firewall Rules
# -----------------------------------------------------------------------------

# Allow health checks from Google's health check ranges
resource "google_compute_firewall" "allow_health_check" {
  name    = "${var.name_prefix}-allow-health-check"
  network = google_compute_network.main.name

  allow {
    protocol = "tcp"
    ports    = ["3000", "8484"]
  }

  source_ranges = ["130.211.0.0/22", "35.191.0.0/16"]
  target_tags   = ["the-desk-vm"]
}

# Allow IAP for SSH and Homarr access
resource "google_compute_firewall" "allow_iap" {
  name    = "${var.name_prefix}-allow-iap"
  network = google_compute_network.main.name

  allow {
    protocol = "tcp"
    ports    = ["22", "7575"]
  }

  # IAP's IP range
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["the-desk-vm"]
}

# Deny all other ingress (explicit)
resource "google_compute_firewall" "deny_all_ingress" {
  name     = "${var.name_prefix}-deny-all-ingress"
  network  = google_compute_network.main.name
  priority = 65534

  deny {
    protocol = "all"
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["the-desk-vm"]
}

# Allow all egress (for container pulls, updates, etc.)
resource "google_compute_firewall" "allow_egress" {
  name      = "${var.name_prefix}-allow-egress"
  network   = google_compute_network.main.name
  direction = "EGRESS"

  allow {
    protocol = "all"
  }

  destination_ranges = ["0.0.0.0/0"]
}

# -----------------------------------------------------------------------------
# Cloud NAT (required for VMs without public IPs to access internet)
# -----------------------------------------------------------------------------

resource "google_compute_router" "main" {
  name    = "${var.name_prefix}-router"
  region  = var.region
  network = google_compute_network.main.id
}

resource "google_compute_router_nat" "main" {
  name                               = "${var.name_prefix}-nat"
  router                             = google_compute_router.main.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# -----------------------------------------------------------------------------
# Secret Manager - Store all secrets
# -----------------------------------------------------------------------------

resource "google_secret_manager_secret" "postgres_password" {
  secret_id = "${var.name_prefix}-postgres-password"
  
  replication {
    auto {}
  }
  
  labels = var.labels
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_secret_manager_secret_version" "postgres_password" {
  secret      = google_secret_manager_secret.postgres_password.id
  secret_data = random_password.postgres_password.result
}

resource "google_secret_manager_secret" "minio_secret_key" {
  secret_id = "${var.name_prefix}-minio-secret-key"
  
  replication {
    auto {}
  }
  
  labels = var.labels
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_secret_manager_secret_version" "minio_secret_key" {
  secret      = google_secret_manager_secret.minio_secret_key.id
  secret_data = random_password.minio_secret_key.result
}

resource "google_secret_manager_secret" "outline_secret_key" {
  secret_id = "${var.name_prefix}-outline-secret-key"
  
  replication {
    auto {}
  }
  
  labels = var.labels
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_secret_manager_secret_version" "outline_secret_key" {
  secret      = google_secret_manager_secret.outline_secret_key.id
  secret_data = random_password.outline_secret_key.result
}

resource "google_secret_manager_secret" "outline_utils_secret" {
  secret_id = "${var.name_prefix}-outline-utils-secret"
  
  replication {
    auto {}
  }
  
  labels = var.labels
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_secret_manager_secret_version" "outline_utils_secret" {
  secret      = google_secret_manager_secret.outline_utils_secret.id
  secret_data = random_password.outline_utils_secret.result
}

# Google OAuth secrets (initially empty, updated after OAuth setup)
resource "google_secret_manager_secret" "google_client_id" {
  secret_id = "${var.name_prefix}-google-client-id"
  
  replication {
    auto {}
  }
  
  labels = var.labels
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_secret_manager_secret_version" "google_client_id" {
  secret      = google_secret_manager_secret.google_client_id.id
  secret_data = var.google_client_id != "" ? var.google_client_id : "PLACEHOLDER_UPDATE_AFTER_OAUTH_SETUP"
}

resource "google_secret_manager_secret" "google_client_secret" {
  secret_id = "${var.name_prefix}-google-client-secret"
  
  replication {
    auto {}
  }
  
  labels = var.labels
  depends_on = [time_sleep.wait_for_apis]
}

resource "google_secret_manager_secret_version" "google_client_secret" {
  secret      = google_secret_manager_secret.google_client_secret.id
  secret_data = var.google_client_secret != "" ? var.google_client_secret : "PLACEHOLDER_UPDATE_AFTER_OAUTH_SETUP"
}

# -----------------------------------------------------------------------------
# Service Account for VM
# -----------------------------------------------------------------------------

resource "google_service_account" "vm" {
  account_id   = "${var.name_prefix}-vm"
  display_name = "The Desk VM Service Account"
}

# Allow VM to access secrets
# Using static secret names to avoid for_each unknown value error
locals {
  secret_names = [
    "${var.name_prefix}-postgres-password",
    "${var.name_prefix}-minio-secret-key",
    "${var.name_prefix}-outline-secret-key",
    "${var.name_prefix}-outline-utils-secret",
    "${var.name_prefix}-google-client-id",
    "${var.name_prefix}-google-client-secret",
  ]
}

resource "google_secret_manager_secret_iam_member" "vm_access" {
  for_each = toset(local.secret_names)
  
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.vm.email}"
  
  depends_on = [
    google_secret_manager_secret.postgres_password,
    google_secret_manager_secret.minio_secret_key,
    google_secret_manager_secret.outline_secret_key,
    google_secret_manager_secret.outline_utils_secret,
    google_secret_manager_secret.google_client_id,
    google_secret_manager_secret.google_client_secret,
  ]
}

# Allow VM to write logs
resource "google_project_iam_member" "vm_logging" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.vm.email}"
}

# Allow VM to write metrics
resource "google_project_iam_member" "vm_monitoring" {
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.vm.email}"
}

# -----------------------------------------------------------------------------
# Persistent Disk for Data
# -----------------------------------------------------------------------------

resource "google_compute_disk" "data" {
  name = "${var.name_prefix}-data"
  type = "pd-ssd"
  zone = var.zone
  size = var.disk_size_gb
  
  labels = var.labels
  lifecycle {
    # Ignore name changes to allow disk restores with different names
    # Ignore snapshot changes as disk may be restored from snapshot                     
    ignore_changes = [name, snapshot]      
  }     
}

# -----------------------------------------------------------------------------
# Compute Engine VM
# -----------------------------------------------------------------------------

resource "google_compute_instance" "main" {
  name         = "${var.name_prefix}-vm"
  machine_type = var.machine_type
  zone         = var.zone
  
  tags = ["the-desk-vm"]
  
  labels = var.labels
  
  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 20
      type  = "pd-standard"
    }
  }
  
  attached_disk {
    source      = google_compute_disk.data.self_link
    device_name = "data-disk"
  }
  
  network_interface {
    subnetwork = google_compute_subnetwork.main.self_link
    # No external IP - access via IAP only
  }
  
  service_account {
    email  = google_service_account.vm.email
    scopes = ["cloud-platform"]
  }
  
  metadata = {
    enable-oslogin = "TRUE"
    domain         = var.domain
    project-id     = var.project_id
  }
  
  metadata_startup_script = file("${path.module}/startup-script.sh")
  
  # Allow stopping for maintenance
  allow_stopping_for_update = true
  
  depends_on = [
    google_secret_manager_secret_version.postgres_password,
    google_secret_manager_secret_version.minio_secret_key,
    google_secret_manager_secret_version.outline_secret_key,
    google_secret_manager_secret_version.outline_utils_secret,
  ]

  lifecycle {                                    
    ignore_changes = [metadata_startup_script]   
  }   
}

# -----------------------------------------------------------------------------
# Instance Group (for Load Balancer)
# -----------------------------------------------------------------------------

resource "google_compute_instance_group" "main" {
  name      = "${var.name_prefix}-instance-group"
  zone      = var.zone
  instances = [google_compute_instance.main.self_link]
  
  named_port {
    name = "http"
    port = 3000
  }

  named_port {
    name = "grist"
    port = 8484
  }
}

# -----------------------------------------------------------------------------
# Health Checks
# -----------------------------------------------------------------------------

resource "google_compute_health_check" "main" {
  name = "${var.name_prefix}-health-check"
  
  timeout_sec         = 5
  check_interval_sec  = 10
  healthy_threshold   = 2
  unhealthy_threshold = 3
  
  http_health_check {
    port         = 3000
    request_path = "/_health"
  }
}

resource "google_compute_health_check" "grist" {
  name = "${var.name_prefix}-grist-health-check"

  timeout_sec         = 5
  check_interval_sec  = 10
  healthy_threshold   = 2
  unhealthy_threshold = 3

  http_health_check {
    port         = 8484
    request_path = "/status"
  }
}

# -----------------------------------------------------------------------------
# Backend Services
# -----------------------------------------------------------------------------

resource "google_compute_backend_service" "main" {
  name        = "${var.name_prefix}-backend"
  port_name   = "http"
  protocol    = "HTTP"
  timeout_sec = 30
  
  health_checks = [google_compute_health_check.main.id]
  
  backend {
    group = google_compute_instance_group.main.self_link
  }
  
  log_config {
    enable      = true
    sample_rate = 1.0
  }
}

resource "google_compute_backend_service" "grist" {
  name        = "${var.name_prefix}-grist-backend"
  port_name   = "grist"
  protocol    = "HTTP"
  timeout_sec = 30

  health_checks = [google_compute_health_check.grist.id]

  backend {
    group = google_compute_instance_group.main.self_link
  }

  log_config {
    enable      = true
    sample_rate = 1.0
  }
}

# -----------------------------------------------------------------------------
# URL Map
# -----------------------------------------------------------------------------

resource "google_compute_url_map" "main" {
  name            = "${var.name_prefix}-url-map"
  default_service = google_compute_backend_service.main.id

  host_rule {
    hosts        = [var.domain]
    path_matcher = "outline-paths"
  }

  host_rule {
    hosts        = ["grist.coloradosun.com"]
    path_matcher = "grist-paths"
  }

  path_matcher {
    name            = "outline-paths"
    default_service = google_compute_backend_service.main.id
  }

  path_matcher {
    name            = "grist-paths"
    default_service = google_compute_backend_service.grist.id
  }
}

# -----------------------------------------------------------------------------
# SSL Certificates (Managed)
# -----------------------------------------------------------------------------

# Existing cert for Outline - unchanged, no disruption
resource "google_compute_managed_ssl_certificate" "main" {
  name = "${var.name_prefix}-ssl-cert"
  
  managed {
    domains = [var.domain]
  }
}

# New cert for Grist subdomain
resource "google_compute_managed_ssl_certificate" "grist" {
  name = "${var.name_prefix}-grist-ssl-cert-v2"

  managed {
    domains = ["grist.coloradosun.com"]
  }
}

# -----------------------------------------------------------------------------
# HTTPS Proxy
# -----------------------------------------------------------------------------

resource "google_compute_target_https_proxy" "main" {
  name    = "${var.name_prefix}-https-proxy"
  url_map = google_compute_url_map.main.id

  # Both certs attached - GCP serves the correct one per hostname automatically
  ssl_certificates = [
    google_compute_managed_ssl_certificate.main.id,
    google_compute_managed_ssl_certificate.grist.id,
  ]
}

# -----------------------------------------------------------------------------
# HTTP Proxy (for redirect to HTTPS)
# -----------------------------------------------------------------------------

resource "google_compute_url_map" "http_redirect" {
  name = "${var.name_prefix}-http-redirect"
  
  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false
  }
}

resource "google_compute_target_http_proxy" "redirect" {
  name    = "${var.name_prefix}-http-proxy"
  url_map = google_compute_url_map.http_redirect.id
}

# -----------------------------------------------------------------------------
# Global IP Address
# -----------------------------------------------------------------------------

resource "google_compute_global_address" "main" {
  name = "${var.name_prefix}-ip"
}

# -----------------------------------------------------------------------------
# Forwarding Rules
# -----------------------------------------------------------------------------

resource "google_compute_global_forwarding_rule" "https" {
  name       = "${var.name_prefix}-https-forwarding"
  target     = google_compute_target_https_proxy.main.id
  port_range = "443"
  ip_address = google_compute_global_address.main.address
}

resource "google_compute_global_forwarding_rule" "http" {
  name       = "${var.name_prefix}-http-forwarding"
  target     = google_compute_target_http_proxy.redirect.id
  port_range = "80"
  ip_address = google_compute_global_address.main.address
}

# -----------------------------------------------------------------------------
# Snapshot Schedule (Daily Backups)
# -----------------------------------------------------------------------------

resource "google_compute_resource_policy" "snapshot_schedule" {
  name   = "${var.name_prefix}-snapshot-schedule"
  region = var.region
  
  snapshot_schedule_policy {
    schedule {
      daily_schedule {
        days_in_cycle = 1
        start_time    = "04:00"  # 4 AM UTC
      }
    }
    
    retention_policy {
      max_retention_days    = var.snapshot_retention_days
      on_source_disk_delete = "KEEP_AUTO_SNAPSHOTS"
    }
    
    snapshot_properties {
      labels            = var.labels
      storage_locations = [var.region]
    }
  }
}

resource "google_compute_disk_resource_policy_attachment" "data" {
  name = google_compute_resource_policy.snapshot_schedule.name
  disk = google_compute_disk.data.name
  zone = var.zone
}

# -----------------------------------------------------------------------------
# Cloud Monitoring - Uptime Check
# -----------------------------------------------------------------------------

resource "google_monitoring_uptime_check_config" "https" {
  display_name = "The Desk HTTPS Uptime"
  timeout      = "10s"
  period       = "60s"
  
  http_check {
    path         = "/_health"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }
  
  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = var.domain
    }
  }
  
  content_matchers {
    content = "OK"
    matcher = "CONTAINS_STRING"
  }
}

resource "google_monitoring_uptime_check_config" "grist" {
  display_name = "Grist HTTPS Uptime"
  timeout      = "10s"
  period       = "60s"

  http_check {
    path         = "/status"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = "grist.coloradosun.com"
    }
  }
}

# -----------------------------------------------------------------------------
# Alert Policy (if alert_email is set)
# -----------------------------------------------------------------------------

resource "google_monitoring_notification_channel" "email" {
  count        = var.alert_email != "" ? 1 : 0
  display_name = "The Desk Admin Email"
  type         = "email"
  
  labels = {
    email_address = var.alert_email
  }
}

resource "google_monitoring_alert_policy" "uptime" {
  count        = var.alert_email != "" ? 1 : 0
  display_name = "The Desk Uptime Alert"
  combiner     = "OR"
  
  conditions {
    display_name = "Uptime check failed"
    
    condition_threshold {
      filter          = "resource.type = \"uptime_url\" AND metric.type = \"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.labels.check_id = \"${google_monitoring_uptime_check_config.https.uptime_check_id}\""
      duration        = "120s"
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      
      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_NEXT_OLDER"
      }
      
      trigger {
        count = 2
      }
    }
  }
  
  notification_channels = [google_monitoring_notification_channel.email[0].id]
  
  alert_strategy {
    auto_close = "604800s"  # 7 days
  }
}

# -----------------------------------------------------------------------------
# IAP Access (if admin_emails are set)
# -----------------------------------------------------------------------------

resource "google_iap_tunnel_instance_iam_member" "admin" {
  for_each = toset(var.admin_emails)
  
  instance = google_compute_instance.main.name
  zone     = var.zone
  role     = "roles/iap.tunnelResourceAccessor"
  member   = "user:${each.value}"
}
