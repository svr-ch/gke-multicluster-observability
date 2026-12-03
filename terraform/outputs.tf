output "project_id" {
  value = local.project_id
}

output "project_number" {
  value = local.project_number
}

output "global_ingress_ip" {
  description = "Single global anycast IP served by Multi-cluster Ingress"
  value       = google_compute_global_address.ingress_ip.address
}

output "app_url" {
  value = var.domain_name != "" ? "https://www.${var.domain_name}" : "http://${google_compute_global_address.ingress_ip.address}"
}

output "clusters" {
  value = {
    for k, c in google_container_cluster.this : k => {
      name     = c.name
      location = c.location
    }
  }
}

output "get_credentials_commands" {
  value = [
    for k, c in google_container_cluster.this :
    "gcloud container clusters get-credentials ${c.name} --location ${c.location} --project ${local.project_id}"
  ]
}

output "artifact_registry" {
  value = "${var.primary_region}-docker.pkg.dev/${local.project_id}/${google_artifact_registry_repository.apps.repository_id}"
}

output "bigquery_datasets" {
  value = [for d in google_bigquery_dataset.logs : "${local.project_id}.${d.dataset_id}"]
}

output "grafana_service_account" {
  value = google_service_account.grafana.email
}

output "managed_cert_name" {
  value = var.domain_name != "" ? google_compute_managed_ssl_certificate.www[0].name : ""
}

output "dns_name_servers" {
  description = "Point your registrar at these if you set domain_name"
  value       = var.domain_name != "" ? google_dns_managed_zone.public[0].name_servers : []
}
