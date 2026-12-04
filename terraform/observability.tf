############################################
# 5. Observability: log sinks -> BigQuery, uptime check, alerting
############################################

# ---------- BigQuery datasets (one per log stream, so IAM stays simple) ----------
locals {
  log_datasets = {
    app_logs = {
      description = "Application container logs (namespace web-apps)"
      filter      = "resource.type=\"k8s_container\" AND resource.labels.namespace_name=\"web-apps\""
    }
    cluster_logs = {
      description = "GKE cluster logs: control plane, nodes, Kubernetes events, audit logs"
      filter      = <<-EOT
        resource.type=("k8s_cluster" OR "k8s_node" OR "k8s_control_plane_component")
        OR log_id("events")
        OR (resource.type="k8s_container" AND resource.labels.namespace_name=("kube-system" OR "gke-mcs") AND resource.labels.container_name!="install-cni")
      EOT
    }
    lb_logs = {
      description = "Global external HTTP(S) load balancer request logs"
      filter      = "resource.type=\"http_load_balancer\""
    }
  }
}

resource "google_bigquery_dataset" "logs" {
  for_each = local.log_datasets

  project                         = local.project_id
  dataset_id                      = each.key
  friendly_name                   = each.key
  description                     = each.value.description
  location                        = "US"
  default_partition_expiration_ms = var.log_retention_days * 24 * 60 * 60 * 1000
  delete_contents_on_destroy      = true
  labels                          = var.labels

  depends_on = [google_project_service.apis]
}

resource "google_logging_project_sink" "to_bq" {
  for_each = local.log_datasets

  project                = local.project_id
  name                   = "sink-${replace(each.key, "_", "-")}-to-bq"
  destination            = "bigquery.googleapis.com/projects/${local.project_id}/datasets/${google_bigquery_dataset.logs[each.key].dataset_id}"
  filter                 = each.value.filter
  unique_writer_identity = true

  bigquery_options {
    use_partitioned_tables = true # one table per log name, partitioned by day
  }
}

resource "google_bigquery_dataset_iam_member" "sink_writer" {
  for_each = local.log_datasets

  project    = local.project_id
  dataset_id = google_bigquery_dataset.logs[each.key].dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.to_bq[each.key].writer_identity
}

# ---------- Uptime check against the global ingress IP ----------
resource "google_monitoring_uptime_check_config" "web" {
  project      = local.project_id
  display_name = "web-global-ingress"
  timeout      = "10s"
  period       = "60s"

  http_check {
    path         = "/healthz"
    port         = 80
    use_ssl      = false
    validate_ssl = false
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = local.project_id
      host       = google_compute_global_address.ingress_ip.address
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_monitoring_notification_channel" "email" {
  count = var.alert_email != "" ? 1 : 0

  project      = local.project_id
  display_name = "Ops e-mail"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

resource "google_monitoring_alert_policy" "uptime" {
  project      = local.project_id
  display_name = "Web endpoint down"
  combiner     = "OR"

  conditions {
    display_name = "Uptime check failing"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.web.uptime_check_id}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1
      duration        = "120s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["resource.label.host"]
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = [for c in google_monitoring_notification_channel.email : c.id]
}

resource "google_monitoring_alert_policy" "pod_restarts" {
  project      = local.project_id
  display_name = "Pods restarting in web-apps"
  combiner     = "OR"

  conditions {
    display_name = "Container restarts > 3 in 10 min"
    condition_threshold {
      filter          = "metric.type=\"kubernetes.io/container/restart_count\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"web-apps\""
      comparison      = "COMPARISON_GT"
      threshold_value = 3
      duration        = "0s"

      aggregations {
        alignment_period     = "600s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.cluster_name", "resource.label.pod_name"]
      }
    }
  }

  notification_channels = [for c in google_monitoring_notification_channel.email : c.id]
}
