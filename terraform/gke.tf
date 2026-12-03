############################################
# 4. Two GKE Standard clusters (primary + secondary/DR) and fleet
############################################
locals {
  clusters = {
    for k, s in local.gke_subnets : k => {
      name     = "gke-${k}"
      region   = s.region
      location = var.zonal_clusters ? "${s.region}-b" : s.region
      subnet   = google_compute_subnetwork.gke[k].id
      master   = s.master
    }
  }
}

resource "google_container_cluster" "this" {
  for_each = local.clusters

  project             = local.project_id
  name                = each.value.name
  location            = each.value.location
  network             = google_compute_network.vpc.id
  subnetwork          = each.value.subnet
  deletion_protection = false

  # Manage node pools separately
  remove_default_node_pool = true
  initial_node_count       = 1
  node_config {
    disk_size_gb    = 30
    disk_type       = "pd-standard"
    service_account = google_service_account.gke_nodes.email
  }

  networking_mode = "VPC_NATIVE"
  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  # Private nodes (no public IPs) – egress via Cloud NAT. Public endpoint kept
  # (restricted by master_authorized_networks) so you can run kubectl from Cloud Shell.
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = each.value.master
  }

  master_authorized_networks_config {
    cidr_blocks {
      cidr_block   = var.master_authorized_cidr
      display_name = "admin"
    }
  }

  workload_identity_config {
    workload_pool = local.workload_pool
  }

  release_channel {
    channel = "REGULAR"
  }

  addons_config {
    http_load_balancing {
      disabled = false
    }
    horizontal_pod_autoscaling {
      disabled = false
    }
  }

  gateway_api_config {
    channel = "CHANNEL_STANDARD"
  }

  # Container + control-plane logs to Cloud Logging
  logging_config {
    enable_components = [
      "SYSTEM_COMPONENTS",
      "WORKLOADS",
      "APISERVER",
      "SCHEDULER",
      "CONTROLLER_MANAGER",
    ]
  }

  # System + kube-state metrics (pods, deployments, HPA) + Managed Prometheus
  monitoring_config {
    enable_components = [
      "SYSTEM_COMPONENTS",
      "POD",
      "DEPLOYMENT",
      "HPA",
    ]
    managed_prometheus {
      enabled = true
    }
  }

  resource_labels = merge(var.labels, { cluster-role = each.key })

  depends_on = [
    google_project_service.apis,
    google_project_iam_member.gke_nodes,
    google_compute_router_nat.nat,
  ]

  lifecycle {
    ignore_changes = [node_config]
  }
}

resource "google_container_node_pool" "web" {
  for_each = local.clusters

  project            = local.project_id
  name               = "web-pool"
  cluster            = google_container_cluster.this[each.key].name
  location           = each.value.location
  initial_node_count = var.node_initial

  autoscaling {
    min_node_count = var.node_min
    max_node_count = var.node_max
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  upgrade_settings {
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type    = var.machine_type
    disk_size_gb    = 30
    disk_type       = "pd-standard" # avoids the small SSD quota on trial accounts
    service_account = google_service_account.gke_nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    tags            = ["gke-node", each.value.name]
    labels          = { pool = "web" }

    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }
  }

  lifecycle {
    ignore_changes = [initial_node_count]
  }
}

resource "google_container_node_pool" "system" {
  for_each = var.create_system_pool ? local.clusters : {}

  project    = local.project_id
  name       = "system-pool"
  cluster    = google_container_cluster.this[each.key].name
  location   = each.value.location
  node_count = 1

  node_config {
    machine_type    = "e2-small"
    disk_size_gb    = 30
    disk_type       = "pd-standard"
    service_account = google_service_account.gke_nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    tags            = ["gke-node", each.value.name]
    labels          = { pool = "system" }

    taint {
      key    = "dedicated"
      value  = "system"
      effect = "NO_SCHEDULE"
    }

    workload_metadata_config {
      mode = "GKE_METADATA"
    }
  }
}

# ---------- Fleet registration + Multi-cluster Services / Ingress ----------
resource "google_gke_hub_membership" "this" {
  for_each = local.clusters

  project       = local.project_id
  membership_id = each.value.name
  location      = "global"

  endpoint {
    gke_cluster {
      resource_link = "//container.googleapis.com/${google_container_cluster.this[each.key].id}"
    }
  }

  authority {
    issuer = "https://container.googleapis.com/v1/${google_container_cluster.this[each.key].id}"
  }

  depends_on = [google_container_node_pool.web]
}

resource "google_gke_hub_feature" "mcs" {
  project    = local.project_id
  name       = "multiclusterservicediscovery"
  location   = "global"
  depends_on = [google_gke_hub_membership.this]
}

resource "google_gke_hub_feature" "mci" {
  project  = local.project_id
  name     = "multiclusteringress"
  location = "global"

  spec {
    multiclusteringress {
      # The primary cluster is the "config cluster" that holds MultiClusterIngress/Service objects
      config_membership = google_gke_hub_membership.this["primary"].id
    }
  }

  depends_on = [
    google_gke_hub_feature.mcs,
    google_project_iam_member.mci_agent,
  ]
}
