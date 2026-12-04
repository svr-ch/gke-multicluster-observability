############################################
# 3. IAM: personas, node SA, workload identities, CI/CD, Grafana
############################################

# ---------- Persona role bundles (least privilege) ----------
locals {
  persona_roles = {
    dev = [
      "roles/container.developer",
      "roles/logging.viewer",
      "roles/monitoring.viewer",
      "roles/cloudtrace.user",
      "roles/artifactregistry.reader",
    ]
    ops = [
      "roles/container.clusterViewer",
      "roles/compute.networkViewer",
      "roles/logging.viewer",
      "roles/monitoring.editor",
    ]
    sre = [
      "roles/container.admin",
      "roles/logging.admin",
      "roles/monitoring.admin",
      "roles/bigquery.dataViewer",
      "roles/bigquery.jobUser",
      "roles/compute.loadBalancerAdmin",
    ]
  }

  persona_members = {
    dev = var.dev_members
    ops = var.ops_members
    sre = var.sre_members
  }

  persona_bindings = merge([
    for persona, roles in local.persona_roles : {
      for pair in setproduct(roles, local.persona_members[persona]) :
      "${persona}|${pair[0]}|${pair[1]}" => { role = pair[0], member = pair[1] }
    }
  ]...)
}

resource "google_project_iam_member" "personas" {
  for_each = local.persona_bindings

  project = local.project_id
  role    = each.value.role
  member  = each.value.member
}

# ---------- GKE node service account (instead of the Compute default SA) ----------
resource "google_service_account" "gke_nodes" {
  project      = local.project_id
  account_id   = "gke-nodes"
  display_name = "GKE node pools (least privilege)"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "gke_nodes" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/monitoring.viewer",
    "roles/stackdriver.resourceMetadata.writer",
    "roles/autoscaling.metricsWriter",
    "roles/artifactregistry.reader",
  ])

  project = local.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.gke_nodes.email}"
}

# ---------- Workload Identity: one GSA per app ----------
locals {
  apps = {
    app-a = [
      "roles/cloudtrace.agent",
      "roles/cloudprofiler.agent",
      "roles/errorreporting.writer",
    ]
    app-b = [
      "roles/cloudtrace.agent",
      "roles/cloudprofiler.agent",
      "roles/errorreporting.writer",
    ]
  }

  app_role_bindings = merge([
    for app, roles in local.apps : {
      for role in roles : "${app}|${role}" => { app = app, role = role }
    }
  ]...)
}

resource "google_service_account" "apps" {
  for_each = local.apps

  project      = local.project_id
  account_id   = "${each.key}-sa"
  display_name = "Workload identity for ${each.key}"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "apps" {
  for_each = local.app_role_bindings

  project = local.project_id
  role    = each.value.role
  member  = "serviceAccount:${google_service_account.apps[each.value.app].email}"
}

# KSA web-apps/<app> may impersonate GSA <app>. The identity pool exists only
# after the first cluster with Workload Identity is created, hence depends_on.
resource "google_service_account_iam_member" "apps_wi" {
  for_each = local.apps

  service_account_id = google_service_account.apps[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${local.workload_pool}[web-apps/${each.key}]"
  depends_on         = [google_container_cluster.this]
}

# App A reads its secret from Secret Manager; App B publishes to Pub/Sub
resource "google_secret_manager_secret_iam_member" "app_a_secret" {
  project   = local.project_id
  secret_id = google_secret_manager_secret.app_a.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.apps["app-a"].email}"
}

resource "google_pubsub_topic_iam_member" "app_b_publisher" {
  project = local.project_id
  topic   = google_pubsub_topic.orders.name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${google_service_account.apps["app-b"].email}"
}

# ---------- CI/CD deployer ----------
resource "google_service_account" "cicd" {
  project      = local.project_id
  account_id   = "cicd-deployer"
  display_name = "CI/CD pipeline deployer"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "cicd" {
  for_each = toset([
    "roles/artifactregistry.writer",
    "roles/container.developer",
  ])

  project = local.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.cicd.email}"
}

# ---------- Grafana reader (BigQuery + Cloud Monitoring) ----------
resource "google_service_account" "grafana" {
  project      = local.project_id
  account_id   = "grafana-reader"
  display_name = "Grafana datasource reader"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "grafana" {
  for_each = toset([
    "roles/bigquery.dataViewer",
    "roles/bigquery.jobUser",
    "roles/monitoring.viewer",
  ])

  project = local.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.grafana.email}"
}

# Optional in-cluster Grafana (see observability/grafana/helm-values.yaml)
resource "google_service_account_iam_member" "grafana_wi" {
  service_account_id = google_service_account.grafana.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${local.workload_pool}[monitoring/grafana]"
  depends_on         = [google_container_cluster.this]
}

# ---------- Fleet service agents for Multi-cluster Ingress / Services ----------
resource "google_project_service_identity" "mci" {
  provider = google-beta
  project  = local.project_id
  service  = "multiclusteringress.googleapis.com"
}

resource "google_project_iam_member" "mci_agent" {
  project = local.project_id
  role    = "roles/container.admin"
  member  = "serviceAccount:${google_project_service_identity.mci.email}"
}

resource "google_project_iam_member" "mcs_importer" {
  project    = local.project_id
  role       = "roles/compute.networkViewer"
  member     = "serviceAccount:${local.workload_pool}[gke-mcs/gke-mcs-importer]"
  depends_on = [google_container_cluster.this]
}
