# Design decisions and rationale

| # | Decision | Why | Trade-off / what production would do |
|---|---|---|---|
| 1 | **Terraform creates the project** (`create_project = true`), no folder | A personal / free-trial account has no Organization, so there is no Folder level. Variables `folder_id` / `org_id` keep the landing-zone pattern ready. | In an enterprise landing zone the project would come from a project factory under a Folder with org policies inherited. |
| 2 | **Custom VPC, no default network** (`auto_create_network = false`) | Every subnet and firewall rule is explicit and reviewable. | – |
| 3 | **Segregated subnets**: one per cluster, proxy-only subnets for LBs, an ops subnet | Matches the brief (GKE / LB / ops separation) and keeps firewall rules and flow logs scoped. | Shared VPC (host project) when a central network team owns ingress/egress – not possible without an Organization. |
| 4 | **VPC-native, private nodes + Cloud NAT** | Nodes have no public IPs; outbound internet (image pulls from Docker Hub, etc.) goes through NAT; Google APIs via Private Google Access. | Public control-plane endpoint kept (restricted by authorized networks) so `kubectl` works from Cloud Shell. Production: private endpoint + bastion / Connect Gateway. |
| 5 | **GKE Standard, zonal clusters, e2-medium, pd-standard 30 GB** | Cheapest layout that still shows node pools, autoscaling and two regions. `pd-standard` avoids the small SSD quota on trial accounts. | Regional clusters (`zonal_clusters = false`) for a 3-zone control plane and nodes. |
| 6 | **Two regions, active/active** (us-central1 + us-east1) | Multi-cluster Ingress sends users to the closest healthy cluster and fails over automatically. | Active/passive is a one-line change: list only the primary in `MultiClusterService.spec.clusters`. |
| 7 | **Multi-cluster Ingress** designed (primary = config cluster); **single-cluster GKE Ingress deployed** | MCI gives one global IP with NEGs in both clusters and health-checked failover, matching the brief. In this project the fleet ingress controller stayed at "Lost connection" (see [troubleshooting #1](troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection)), so the same global IP is served by a GKE Ingress on gke-primary. | Cross-cluster failover at the LB is not active. Options: fix MCI with Google support, or a Terraform-managed global LB with standalone NEGs from both clusters. |
| 8 | **Container-native load balancing (NEGs)** | LB sends traffic directly to pod IPs: fewer hops, accurate health checks. | – |
| 9 | **Cloud Armor** via BackendConfig | WAF (SQLi/XSS) + per-IP rate limit at the edge. | Adaptive Protection / Managed Protection Plus cost extra. |
| 10 | **Workload Identity**, one GSA per app | No JSON keys in pods; least privilege per app (App A: Secret Manager; App B: Pub/Sub publisher). | – |
| 11 | **App B uses Pub/Sub** rather than Cloud SQL / Memorystore | Keeps both apps stateless and costs near zero. PSA is provisioned so Cloud SQL HA / Memorystore can be added later. | Cloud SQL HA + cross-region replica and Memorystore were skipped for cost (see "Skipped items"). |
| 12 | **Structured JSON logs** with `status`, `latency_ms`, `cluster`, `trace` | The GKE agent turns them into `jsonPayload`, which the sink turns into BigQuery columns. Dashboards read them directly; no parsing. | Field types are inferred on first write: keep a field's type stable or BigQuery rejects rows. |
| 13 | **Three BigQuery datasets** (`app_logs`, `cluster_logs`, `lb_logs`) with **partitioned tables** | Separate IAM and retention per stream; partitioning keeps queries cheap (`$__timeFilter` prunes partitions). | – |
| 14 | **Grafana: BigQuery for log analytics, Cloud Monitoring for metrics** | Restart counts and CPU/memory are metrics, not logs; Cloud Monitoring has the exact values. A BigQuery version of the restarts panel is in `06_pod_restarts_from_events.sql`. | Managed Service for Prometheus (enabled) can feed Grafana via PromQL too. |
| 15 | **HPA on CPU 60%**, PDB `minAvailable: 1`, `maxUnavailable: 0` rollouts, `preStop` sleep | Zero-downtime updates and safe node upgrades. | Custom-metric HPA (requests/sec) via Managed Prometheus adapter. |

## Skipped or reduced items (free tier / cost)

| Item from the brief | Status | Reason |
|---|---|---|
| Shared VPC | Skipped (optional in brief) | Needs an Organization. |
| Anthos Service Mesh (mTLS, traffic shaping) | Skipped (optional in brief) | GKE Enterprise feature; adds sidecars that exceed e2-medium capacity. Canary is still possible with two Deployments behind one MCS. |
| Cloud SQL HA, Memorystore replication, Firestore | Skipped | Cost. App B is stateless with Pub/Sub. PSA range is in place to add them. |
| Binary Authorization | Not enforced | Documented as an enhancement: enable the API and a policy requiring attestations from Cloud Build. |
| GKE etcd backups | Managed by Google for GKE; Backup for GKE is a paid add-on | – |
| Cloud Profiler | Role granted, agent not bundled | The Python profiler agent needs a C toolchain in the image; left out to keep images small. |
| HTTPS with Google-managed cert | Optional | Requires a domain you own (`domain_name`). Without it the app is served over HTTP on the global IP. |

## Changes made during implementation

| Planned | What was actually deployed | Why |
|---|---|---|
| Multi-cluster Ingress across both clusters | Single-cluster GKE Ingress on `gke-primary`, same global IP and Cloud Armor policy | Fleet ingress controller never connected ([troubleshooting #1](troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection)); time-boxed |
| Cross-cluster failover test (`05-failover-test.sh`) | Not run | Needs MCI. Resilience shown instead by the pod restart and HPA tests ([evidence](evidence/README.md)) |
| Build images with Docker in Cloud Shell | **Cloud Build** (default in `01-build-and-push.sh`) | Docker pushes from Cloud Shell to Artifact Registry failed with `connection refused`; Cloud Build ran in about 36 s per image inside Google's network |
| HPA test from Cloud Shell to the public IP | Load generated **inside** `gke-primary` against the Service | The Cloud Armor rate-limit rule (600 req/min/IP) correctly throttled a single client IP |
| Cluster sink includes `gmp-system` | `gmp-system` and `install-cni` excluded | BigQuery schema conflicts rejected 2,283 rows ([troubleshooting #4](troubleshooting.md#4-bigquery-log-sink-silently-dropped-2283-log-rows)) |
| Fleet memberships managed by Terraform | Memberships re-registered with `gcloud` during MCI debugging | Same names, so `terraform destroy` still deletes them; `terraform plan` may show drift on the hub resources |

## Observations from the tests

* **HPA:** app-a went 2 → 4 → 6 replicas about a minute after load started. At 6 replicas CPU levelled
  at about 490% of the 100m request, i.e. every pod at its 500m limit. The next levers are a higher
  `maxReplicas` (the node-pool autoscaler, 1–3 nodes, then adds capacity) or larger CPU requests per pod.
* **Self-healing:** stopping app-b's main process restarted the container in place (`RESTARTS 1`). The
  remaining replica briefly exceeded the CPU target and the HPA added two pods, then scaled back down.
* **SLO:** app-a availability was below the 99.5% target because the synthetic load deliberately calls
  `/api/error`. A production SLO query should exclude synthetic and test endpoints.
