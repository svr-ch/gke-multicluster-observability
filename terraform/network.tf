############################################
# 2. Networking: VPC, segregated subnets, NAT, firewall, PSA
############################################
locals {
  # Address plan (documented in docs/design-decisions.md)
  gke_subnets = {
    primary = {
      region   = var.primary_region
      name     = "gke-primary-subnet"
      nodes    = "10.10.0.0/20"
      pods     = "10.20.0.0/16"
      services = "10.30.0.0/20"
      master   = "172.16.0.0/28"
    }
    secondary = {
      region   = var.secondary_region
      name     = "gke-secondary-subnet"
      nodes    = "10.11.0.0/20"
      pods     = "10.21.0.0/16"
      services = "10.31.0.0/20"
      master   = "172.16.0.16/28"
    }
  }

  # Proxy-only subnets for regional internal L7 load balancers (one per region)
  lb_subnets = {
    primary   = { region = var.primary_region, cidr = "10.40.0.0/23" }
    secondary = { region = var.secondary_region, cidr = "10.41.0.0/23" }
  }

  regions = toset([var.primary_region, var.secondary_region])
}

resource "google_compute_network" "vpc" {
  project                         = local.project_id
  name                            = "vpc-web-platform"
  auto_create_subnetworks         = false
  routing_mode                    = "GLOBAL"
  delete_default_routes_on_create = false
  depends_on                      = [google_project_service.apis]
}

resource "google_compute_subnetwork" "gke" {
  for_each = local.gke_subnets

  project                  = local.project_id
  name                     = each.value.name
  region                   = each.value.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = each.value.nodes
  private_ip_google_access = true # Google APIs reachable without public IPs

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = each.value.pods
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = each.value.services
  }

  log_config {
    aggregation_interval = "INTERVAL_5_MIN"
    flow_sampling        = 0.1
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_subnetwork" "lb_proxy" {
  for_each = local.lb_subnets

  project       = local.project_id
  name          = "lb-proxy-${each.key}-subnet"
  region        = each.value.region
  network       = google_compute_network.vpc.id
  ip_cidr_range = each.value.cidr
  purpose       = "REGIONAL_MANAGED_PROXY"
  role          = "ACTIVE"
}

resource "google_compute_subnetwork" "ops" {
  project                  = local.project_id
  name                     = "ops-monitoring-subnet"
  region                   = var.primary_region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = "10.50.0.0/24"
  private_ip_google_access = true
}

# ---------- Cloud NAT: outbound internet for private nodes ----------
resource "google_compute_router" "router" {
  for_each = local.regions

  project = local.project_id
  name    = "cr-${each.value}"
  region  = each.value
  network = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "nat" {
  for_each = local.regions

  project                            = local.project_id
  name                               = "nat-${each.value}"
  router                             = google_compute_router.router[each.value].name
  region                             = each.value
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# ---------- Private Service Access (for Cloud SQL / Memorystore if added later) ----------
resource "google_compute_global_address" "psa_range" {
  project       = local.project_id
  name          = "psa-google-managed-services"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 20
  network       = google_compute_network.vpc.id
}

resource "google_service_networking_connection" "psa" {
  network                 = google_compute_network.vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.psa_range.name]
  deletion_policy         = "ABANDON"
}

# ---------- Firewall ----------
resource "google_compute_firewall" "allow_internal" {
  project   = local.project_id
  name      = "fw-allow-internal"
  network   = google_compute_network.vpc.name
  direction = "INGRESS"
  priority  = 1000
  source_ranges = [
    "10.0.0.0/8",
    "172.16.0.0/24",
  ]
  allow { protocol = "tcp" }
  allow { protocol = "udp" }
  allow { protocol = "icmp" }

  log_config { metadata = "INCLUDE_ALL_METADATA" }
}

resource "google_compute_firewall" "allow_lb_health_checks" {
  project       = local.project_id
  name          = "fw-allow-gclb-health-checks"
  network       = google_compute_network.vpc.name
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
  target_tags   = ["gke-node"]
  allow {
    protocol = "tcp"
    ports    = ["8080", "10256", "30000-32767"]
  }

  log_config { metadata = "INCLUDE_ALL_METADATA" }
}

resource "google_compute_firewall" "allow_iap_ssh" {
  project       = local.project_id
  name          = "fw-allow-iap-ssh"
  network       = google_compute_network.vpc.name
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = ["35.235.240.0/20"]
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# ---------- Global static IP for the multi-cluster ingress ----------
resource "google_compute_global_address" "ingress_ip" {
  project    = local.project_id
  name       = "web-global-ip"
  depends_on = [google_project_service.apis]
}
