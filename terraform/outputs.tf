# =============================================================================
# OUTPUTS
# =============================================================================

output "load_balancer_ip" {
  description = "IP address of the load balancer - point your DNS here"
  value       = google_compute_global_address.main.address
}

output "vm_name" {
  description = "Name of the VM instance"
  value       = google_compute_instance.main.name
}

output "vm_zone" {
  description = "Zone of the VM instance"
  value       = google_compute_instance.main.zone
}

output "ssh_command" {
  description = "Command to SSH into the VM via IAP"
  value       = "gcloud compute ssh ${google_compute_instance.main.name} --zone=${var.zone} --tunnel-through-iap --project=${var.project_id}"
}

output "homarr_tunnel_command" {
  description = "Command to access Homarr dashboard via IAP tunnel"
  value       = "gcloud compute start-iap-tunnel ${google_compute_instance.main.name} 7575 --local-host-port=localhost:7575 --zone=${var.zone} --project=${var.project_id}"
}

output "oauth_redirect_uri" {
  description = "Redirect URI to configure in Google OAuth credentials"
  value       = "https://${var.domain}/auth/google.callback"
}

output "dns_instructions" {
  description = "DNS configuration instructions"
  value       = <<-EOT
    
    Configure your DNS with the following record:
    
    Type: A
    Name: ${split(".", var.domain)[0]}
    Value: ${google_compute_global_address.main.address}
    TTL: 300 (or your preferred value)
    
    If using Cloudflare or another proxy, ensure it's in "DNS only" mode
    (gray cloud) so the GCP load balancer can terminate SSL.
    
  EOT
}

output "next_steps" {
  description = "Next steps after terraform apply"
  value       = <<-EOT
    
    ============================================================
    NEXT STEPS
    ============================================================
    
    1. Configure DNS:
       Point ${var.domain} to ${google_compute_global_address.main.address}
    
    2. Wait for SSL certificate provisioning (can take up to 24 hours)
       Check status: gcloud compute ssl-certificates describe ${var.name_prefix}-ssl-cert --global
    
    3. Create Google OAuth credentials:
       a. Go to https://console.cloud.google.com/apis/credentials
       b. Create OAuth 2.0 Client ID (Web application)
       c. Add authorized redirect URI: https://${var.domain}/auth/google.callback
       d. Copy Client ID and Secret
    
    4. Update OAuth secrets in Secret Manager:
       gcloud secrets versions add ${var.name_prefix}-google-client-id --data-file=- <<< "YOUR_CLIENT_ID"
       gcloud secrets versions add ${var.name_prefix}-google-client-secret --data-file=- <<< "YOUR_CLIENT_SECRET"
    
    5. Restart the VM to pick up new secrets:
       gcloud compute instances reset ${google_compute_instance.main.name} --zone=${var.zone}
    
    6. Access The Desk at https://${var.domain}
    
  EOT
}
