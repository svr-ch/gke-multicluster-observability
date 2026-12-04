# GKE Multi-Cluster Web Platform with Full Observability

Two GKE clusters in two regions, two stateless web applications behind one global load
balancer (Multi-cluster Ingress), and an observability stack built on Cloud Logging →
BigQuery, Cloud Monitoring, Cloud Trace, Error Reporting and Grafana. Everything is reproducible
with Terraform plus a few scripts.

![architecture](https://img.shields.io/badge/IaC-Terraform-7B42BC) ![gke](https://img.shields.io/badge/GKE-2%20clusters-4285F4) ![obs](https://img.shields.io/badge/Observability-BigQuery%20%2B%20Grafana-F46800)

## Results at a glance

| | |
|---|---|
| **Endpoint** | `http://136.68.80.42/` (app-a) and `/app-b/` (app-b) via a global external Application LB + Cloud Armor |
| **Clusters** | `gke-primary` (us-central1-b) and `gke-secondary` (us-east1-b), private nodes, fleet members, both running both apps |
| **Grafana** | 12-panel dashboard on Grafana Cloud (BigQuery + Cloud Monitoring) |
| **BigQuery** | 3 log datasets, 10 sample queries with saved results |
| **Troubleshooting** | 4 real incidents written up, plus 10 smaller setup issues ([troubleshooting.md](docs/troubleshooting.md)) |
| **Evidence** | [docs/evidence/](docs/evidence) (screenshots, query results, command output) |

> **Deviation from the design:** Multi-cluster Ingress was built (Terraform and manifests are in the repo),
> but the fleet ingress controller stayed at *"Lost connection"* in this project. The global IP is served by a
> single-cluster GKE Ingress on `gke-primary` instead. Investigation:
> [troubleshooting #1](docs/troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection);
> trade-offs: [design-decisions.md](docs/design-decisions.md#changes-made-during-implementation).

## What is here

| Path | Contents |
|---|---|
| [`terraform/`](terraform) | Project, APIs, VPC + subnets, Cloud NAT, firewall, PSA, IAM personas, Workload Identity, 2 GKE clusters, fleet + Multi-cluster Ingress, Artifact Registry, Secret Manager, Pub/Sub, Cloud Armor, log sinks → BigQuery, uptime check, alerts |
| [`apps/app-a`](apps/app-a) | Web App A – storefront API (Flask). JSON logs, OpenTelemetry → Cloud Trace, Secret Manager, calls App B |
| [`apps/app-b`](apps/app-b) | Web App B – orders API (Flask) publishing to Pub/Sub |
| [`k8s/`](k8s) | Kustomize base + per-cluster overlays (Deployments, Services, HPA, PDB, BackendConfig, internal LB), multi-cluster ingress, single-cluster fallback, load generator |
| [`observability/bigquery`](observability/bigquery) | 10 sample log-analysis queries |
| [`observability/grafana`](observability/grafana) | Importable dashboard (12 panels), datasource setup, in-cluster Helm option |
| [`scripts/`](scripts) | Build, deploy, load, HPA test, failover test, BigQuery evidence export, teardown |
| [`docs/`](docs) | [Architecture](docs/architecture.md) · [Setup guide](docs/setup-guide.md) · [Design decisions](docs/design-decisions.md) · [BigQuery schema & queries](docs/bigquery.md) · [Troubleshooting](docs/troubleshooting.md) · [Evidence](docs/evidence) |

## Architecture

```mermaid
flowchart LR
  U([Users]) --> LB["Global HTTPS LB<br/>Multi-cluster Ingress + Cloud Armor"]
  LB --> P["gke-primary<br/>us-central1<br/>app-a ×3 · app-b ×2"]
  LB --> S["gke-secondary<br/>us-east1<br/>app-a ×3 · app-b ×2"]
  P & S --> L[Cloud Logging] --> BQ[(BigQuery)] --> G[Grafana]
  P & S --> M[Cloud Monitoring] --> G
  P & S --> T[Cloud Trace / Error Reporting]
```

Full diagram, address plan and request walkthrough: [docs/architecture.md](docs/architecture.md).

## Quick start (Cloud Shell)

```bash
git clone https://github.com/svr-ch/gke-multicluster-observability.git && cd gke-multicluster-observability
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # edit project_id, billing_account
terraform -chdir=terraform init && terraform -chdir=terraform apply
./scripts/01-build-and-push.sh                 # Cloud Build
SINGLE_CLUSTER=1 ./scripts/02-deploy-apps.sh   # or without SINGLE_CLUSTER when MCI is healthy
./scripts/03-start-loadgen.sh
curl -s http://$(terraform -chdir=terraform output -raw global_ingress_ip)/ | jq
```

Full instructions, including Cloud Shell preparation (Terraform install, quota project, git identity):
[docs/setup-guide.md](docs/setup-guide.md).

## Endpoints

| URL | Served by | Purpose |
|---|---|---|
| `/` | app-a | Shows the cluster, region and pod that answered |
| `/api/products` | app-a | Normal traffic (≈2% simulated errors) |
| `/api/checkout` | app-a → app-b | East-west call, single distributed trace |
| `/api/slow?ms=800` | app-a | Latency tail for percentile panels |
| `/api/error` | app-a | Exception for Error Reporting |
| `/api/cpu?seconds=1` | app-a | CPU burn for the HPA test |
| `/app-b/`, `/app-b/orders` (GET/POST) | app-b | Orders API, publishes to Pub/Sub |

## Assessment checklist

| Requirement | Where |
|---|---|
| Working cluster with accessible endpoint | [clusters](docs/evidence/screenshots/01-gke-clusters.png), [endpoint](docs/evidence/screenshots/02-app-endpoint-browser.png), [load balancers](docs/evidence/screenshots/03-load-balancers.png), [curl output](docs/evidence/logs/01-curl-endpoints.txt) |
| Grafana dashboard screenshot / export | [top](docs/evidence/screenshots/04-grafana-dashboard-top.png), [bottom](docs/evidence/screenshots/04b-grafana-dashboard-bottom.png), [dashboard.json](observability/grafana/dashboard.json) |
| Sample BigQuery queries | [queries](observability/bigquery), [console screenshot](docs/evidence/screenshots/05-bigquery-console-latency-query.png), [results](docs/evidence/bigquery), [schema](docs/bigquery.md) |
| Troubleshooting scenario | [docs/troubleshooting.md](docs/troubleshooting.md) (primary: BigQuery sink schema conflict) |
| Terraform for the whole setup | [terraform/](terraform) |
| Architecture diagram, setup steps, schema, design rationale | [architecture](docs/architecture.md), [setup guide](docs/setup-guide.md), [BigQuery](docs/bigquery.md), [design decisions](docs/design-decisions.md) |
| Coverage of every item in the brief | [docs/requirement-coverage.md](docs/requirement-coverage.md) (23 done, 5 partial, 10 not done) |
| Extras | [Cloud Trace](docs/evidence/screenshots/06-cloud-trace-waterfall.png), [Error Reporting](docs/evidence/screenshots/07-error-reporting.png), [HPA test](docs/evidence/logs/02-hpa-scaling.txt), [restart demo](docs/evidence/logs/03-pod-restart-demo.txt) |

## Cost and cleanup

Sized for free-trial credit (zonal clusters, e2-medium, 30 GB standard disks). Remove
everything with `./scripts/99-teardown.sh`. Items skipped for cost are listed in
[design-decisions.md](docs/design-decisions.md#skipped-or-reduced-items-free-tier--cost).
