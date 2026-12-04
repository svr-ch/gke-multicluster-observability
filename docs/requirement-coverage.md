# Requirement coverage

How each item of the assignment brief was met. **23 done, 5 partial, 10 not done** (38 items). Items not done are optional in the brief, need a domain or an Organization, were skipped for cost under the free-tier note, or depend on Multi-cluster Ingress ([troubleshooting #1](troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection)).

Evidence index: [evidence/README.md](evidence/README.md) · Rationale: [design-decisions.md](design-decisions.md)

| Brief section | Item | Status | Detail | Evidence |
| --- | --- | --- | --- | --- |
| 1. Project & governance | Resource hierarchy (Folder → Project) | ⚠️ Partial | New project created by Terraform. No folder: a personal account has no Organization. Terraform accepts a `folder_id` | [project.tf](../terraform/project.tf) |
| 1. Project & governance | IAM roles for Dev, Ops, SRE and CI/CD | ✅ Done | Role sets per persona plus a `cicd-deployer` service account. Only SRE has a member | [iam.tf](../terraform/iam.tf) |
| 1. Project & governance | Segregated subnets: GKE, load balancers, ops | ✅ Done | 2 GKE subnets, 2 load-balancer subnets, 1 ops subnet | [network.tf](../terraform/network.tf), [architecture](architecture.md) |
| 1. Project & governance | Central logging and monitoring sinks | ✅ Done | 3 log sinks to BigQuery, an uptime check, 2 alert policies | [observability.tf](../terraform/observability.tf) |
| 1. Project & governance | Shared VPC (optional) | ❌ Not done | Skipped: needs an Organization |  |
| 1. Project & governance | Private Service Access, Cloud NAT, firewall rules | ✅ Done | All in Terraform | [network.tf](../terraform/network.tf) |
| 2. Clusters & networking | Two GKE Standard clusters in us-central1 and us-east1 | ✅ Done | Zonal clusters (one zone per region) to save cost | [01](evidence/screenshots/01-gke-clusters.png) |
| 2. Clusters & networking | General-purpose node pool, same in both clusters | ✅ Done | `web-pool`, autoscaling from 1 to 3 nodes | [01b](evidence/screenshots/01b-private-nodes-no-public-ip.png) |
| 2. Clusters & networking | Separate system node pool (optional) | ⚠️ Partial | In Terraform but switched off to save cost | [gke.tf](../terraform/gke.tf) |
| 2. Clusters & networking | VPC-native clusters, a subnet per cluster | ✅ Done |  | [gke.tf](../terraform/gke.tf) |
| 2. Clusters & networking | Internal load balancers for east-west traffic | ✅ Done | `app-b-internal` in each region | [03](evidence/screenshots/03-load-balancers.png) |
| 2. Clusters & networking | Cloud DNS | ❌ Not done | In Terraform, created only with a domain; none available |  |
| 2. Clusters & networking | Active/active | ⚠️ Partial | Both clusters run both apps; public traffic reaches only gke-primary |  |
| 3. Applications | App A: stateless, several pods, ConfigMaps and secrets, HPA | ✅ Done | Scaling tested from 2 to 6 replicas. Secret comes from Secret Manager | [HPA log](evidence/logs/02-hpa-scaling.txt) |
| 3. Applications | App B: stateless, uses Pub/Sub, runs in both clusters | ✅ Done | Publishes orders to Pub/Sub | [curl output](evidence/logs/01-curl-endpoints.txt) |
| 3. Applications | Global LB with Multi-cluster Ingress/Services and failover | ⚠️ Partial | Multi-cluster Services done. Multi-cluster Ingress built but stuck at "Lost connection"; single-cluster Ingress used, so cross-cluster failover is not live | [troubleshooting #1](troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection) |
| 3. Applications | Service mesh (optional) | ❌ Not done | Skipped. Tracing works through OpenTelemetry instead |  |
| 4. Traffic flow | DNS name pointing to the load balancer | ❌ Not done | No domain; users reach the bare IP |  |
| 4. Traffic flow | HTTPS termination at the edge | ❌ Not done | HTTP only: a Google-managed certificate needs a domain |  |
| 4. Traffic flow | Path-based routing and Cloud Armor | ✅ Done | `/app-b/*` goes to app-b. Rules block SQL injection and XSS and limit each client to 600 requests a minute | [platform.tf](../terraform/platform.tf) |
| 4. Traffic flow | Geo routing across clusters | ❌ Not done | Depends on Multi-cluster Ingress |  |
| 4. Traffic flow | LB → NEGs → Ingress → Service → pods | ✅ Done | Container-native routing to pods; rolling updates without downtime | [02](evidence/screenshots/02-app-endpoint-browser.png), [03](evidence/screenshots/03-load-balancers.png) |
| 4. Traffic flow | Logs and traces collected | ✅ Done |  | [06](evidence/screenshots/06-cloud-trace-waterfall.png) |
| 5. Observability | Container, LB, VPC flow and firewall logs | ✅ Done |  | [bigquery.md](bigquery.md) |
| 5. Observability | Pod CPU/memory, HPA events, LB request and error data | ✅ Done | Node health is in Cloud Monitoring but not on the dashboard | [04b](evidence/screenshots/04b-grafana-dashboard-bottom.png) |
| 5. Observability | App and cluster logs exported to BigQuery | ✅ Done | Includes the sink schema-conflict fix | [05](evidence/screenshots/05-bigquery-console-latency-query.png), [troubleshooting #4](troubleshooting.md#4-bigquery-log-sink-silently-dropped-2283-log-rows) |
| 5. Observability | Cloud-hosted Grafana with the 4 required panels | ✅ Done | 12 panels | [04](evidence/screenshots/04-grafana-dashboard-top.png), [04b](evidence/screenshots/04b-grafana-dashboard-bottom.png) |
| 5. Observability | Cloud Trace | ✅ Done |  | [06](evidence/screenshots/06-cloud-trace-waterfall.png) |
| 5. Observability | Error Reporting | ✅ Done |  | [07](evidence/screenshots/07-error-reporting.png) |
| 5. Observability | Cloud Profiler | ❌ Not done | Permission granted; profiler agent not in the images |  |
| 5. Observability | Managed Prometheus and uptime checks (optional) | ✅ Done |  | [gke.tf](../terraform/gke.tf), [observability.tf](../terraform/observability.tf) |
| 6. HA & DR | Two clusters in two regions | ✅ Done |  | [01](evidence/screenshots/01-gke-clusters.png) |
| 6. HA & DR | Automatic failover through Multi-cluster Ingress | ❌ Not done | Depends on Multi-cluster Ingress |  |
| 6. HA & DR | Cross-region storage (Cloud SQL, Memorystore, Firestore) | ❌ Not done | Skipped for cost; both apps are stateless |  |
| 6. HA & DR | Backups | ⚠️ Partial | Artifact Registry clean-up policies only; Backup for GKE not configured |  |
| 7. Security | Workload Identity, Secret Manager, private nodes, Cloud Armor | ✅ Done |  | [02](evidence/screenshots/02-app-endpoint-browser.png) (`secret_loaded: true`) |
| 7. Security | Binary Authorization | ❌ Not done | Not enforced |  |
| 8. Deliverables | Terraform, architecture diagram, setup steps, BigQuery schema and queries, design decisions | ✅ Done |  | [terraform/](../terraform), [docs/](.) |
