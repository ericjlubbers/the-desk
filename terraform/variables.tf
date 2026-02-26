# =============================================================================
# REQUIRED VARIABLES
# =============================================================================

variable "project_id" {
  description = "GCP project ID"
  type        = string
}

variable "domain" {
  description = "Domain name for The Desk (e.g., desk.coloradosun.com)"
  type        = string
  default     = "desk.coloradosun.com"
}

# =============================================================================
# OPTIONAL VARIABLES - Defaults are set for The Desk
# =============================================================================

variable "region" {
  description = "GCP region"
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "GCP zone"
  type        = string
  default     = "us-central1-a"
}

variable "machine_type" {
  description = "VM machine type"
  type        = string
  default     = "e2-small"
}

variable "disk_size_gb" {
  description = "Size of the data disk in GB"
  type        = number
  default     = 20
}

variable "snapshot_retention_days" {
  description = "Number of days to retain disk snapshots"
  type        = number
  default     = 7
}

# =============================================================================
# ADMIN CONFIGURATION
# =============================================================================

variable "admin_emails" {
  description = "List of admin email addresses for IAP access and alerts"
  type        = list(string)
  default     = []
  # Example: ["admin@coloradosun.com"]
}

variable "alert_email" {
  description = "Email address for monitoring alerts"
  type        = string
  default     = ""
  # Example: "alerts@coloradosun.com"
}

# =============================================================================
# GOOGLE OAUTH (Set after creating OAuth credentials)
# =============================================================================

variable "google_client_id" {
  description = "Google OAuth Client ID (leave empty initially)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "google_client_secret" {
  description = "Google OAuth Client Secret (leave empty initially)"
  type        = string
  default     = ""
  sensitive   = true
}

# =============================================================================
# RESOURCE NAMING
# =============================================================================

variable "name_prefix" {
  description = "Prefix for all resource names"
  type        = string
  default     = "the-desk"
}

variable "labels" {
  description = "Labels to apply to all resources"
  type        = map(string)
  default = {
    app         = "the-desk"
    environment = "production"
    managed-by  = "terraform"
  }
}
