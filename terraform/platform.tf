############################################
# 6. Platform services: Artifact Registry, Secret Manager, Pub/Sub,
#    Cloud Armor, Cloud DNS + managed certificate (optional)
############################################

# ---------- Artifact Registry ----------
resource "google_artifact_registry_repository" "apps" {
  project       = local.project_id
  location      = var.primary_region
  repository_id = "web-apps"
  description   = "Container images for web applications A and B"
  format        = "DOCKER"
  labels        = var.labels

  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "keep-last-10"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }
  cleanup_policies {
    id     = "delete-untagged-after-7d"
    action = "DELETE"
    condition {
      tag_state  = "UNTAGGED"
      older_than = "604800s"
    }
  }

  depends_on = [google_project_service.apis]
}

# ---------- Secret Manager (App A reads this via Workload Identity) ----------
resource "random_password" "app_a_api_key" {
  length  = 24
  special = false
}

resource "google_secret_manager_secret" "app_a" {
  project   = local.project_id
  secret_id = "app-a-api-key"
  labels    = var.labels

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "app_a" {
  secret      = google_secret_manager_secret.app_a.id
  secret_data = random_password.app_a_api_key.result
}

# ---------- Pub/Sub (App B publishes order events) ----------
resource "google_pubsub_topic" "orders" {
  project                    = local.project_id
  name                       = "orders"
  labels                     = var.labels
  message_retention_duration = "86400s"
  depends_on                 = [google_project_service.apis]
}

resource "google_pubsub_subscription" "orders_audit" {
  project                    = local.project_id
  name                       = "orders-audit"
  topic                      = google_pubsub_topic.orders.id
  ack_deadline_seconds       = 20
  message_retention_duration = "86400s"
  expiration_policy {
    ttl = ""
  }
}

# ---------- Cloud Armor WAF (attached through BackendConfig) ----------
resource "google_compute_security_policy" "waf" {
  project     = local.project_id
  name        = "web-waf"
  description = "OWASP SQLi/XSS protection and simple rate limiting"

  rule {
    action   = "deny(403)"
    priority = 1000
    match {
      expr {
        expression = "evaluatePreconfiguredWaf('sqli-v33-stable', {'sensitivity': 1})"
      }
    }
    description = "Block SQL injection"
  }

  rule {
    action   = "deny(403)"
    priority = 1001
    match {
      expr {
        expression = "evaluatePreconfiguredWaf('xss-v33-stable', {'sensitivity': 1})"
      }
    }
    description = "Block XSS"
  }

  rule {
    action   = "throttle"
    priority = 2000
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
    rate_limit_options {
      conform_action = "allow"
      exceed_action  = "deny(429)"
      enforce_on_key = "IP"
      rate_limit_threshold {
        count        = 600
        interval_sec = 60
      }
    }
    description = "600 req/min per client IP"
  }

  rule {
    action   = "allow"
    priority = 2147483647
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
    description = "Default allow"
  }

  depends_on = [google_project_service.apis]
}

# ---------- Optional: Cloud DNS + Google-managed certificate ----------
resource "google_dns_managed_zone" "public" {
  count = var.domain_name != "" ? 1 : 0

  project     = local.project_id
  name        = "public-zone"
  dns_name    = "${var.domain_name}."
  description = "Public zone for ${var.domain_name}"
  depends_on  = [google_project_service.apis]
}

resource "google_dns_record_set" "www" {
  count = var.domain_name != "" ? 1 : 0

  project      = local.project_id
  managed_zone = google_dns_managed_zone.public[0].name
  name         = "www.${var.domain_name}."
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_global_address.ingress_ip.address]
}

resource "google_compute_managed_ssl_certificate" "www" {
  count = var.domain_name != "" ? 1 : 0

  project = local.project_id
  name    = "www-managed-cert"
  managed {
    domains = ["www.${var.domain_name}."]
  }
}
