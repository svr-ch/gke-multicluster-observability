# Troubleshooting

These are real issues hit while building and running this project (2026-12-03/04). Each one
follows the same structure: **symptom → investigation → root cause → fix → verification**. The raw
command output is in [`docs/evidence/logs/`](evidence/logs).

**Primary scenario for the assessment: [#4 – BigQuery log sink rejecting rows](#4-bigquery-log-sink-silently-dropped-2283-log-rows).**
It was found entirely through the observability stack built here (Error Reporting → BigQuery
`export_errors` → schema error detail), fixed in Terraform, and verified with a before/after query.

| # | Issue | Area | Outcome |
|---|---|---|---|
| 1 | Multi-cluster Ingress stuck at "Lost connection" | Networking / fleet | Workaround: single-cluster Ingress |
| 2 | 404s logged as exceptions and returned as 500 | Application | Fixed in code |
| 3 | Every deploy caused minutes of 502s | Kubernetes manifests | Fixed in manifests |
| 4 | BigQuery log sink silently dropped 2,283 rows | Logging / BigQuery | Fixed in Terraform |
| 5 | Smaller setup issues (8) | Tooling / IAM | Fixed, documented below |

---

## 1. Multi-cluster Ingress stuck at "Lost connection"

**Symptom.** The last step of `scripts/02-deploy-apps.sh` failed:
`no matches for kind "MultiClusterService" in version "networking.gke.io/v1" – ensure CRDs are installed first`.
The browser showed `ERR_EMPTY_RESPONSE` on `136.68.80.42`: the global IP was reserved but no load
balancer existed ([screenshot](evidence/screenshots/ts1-global-ip-without-load-balancer.png)).

[![ERR_EMPTY_RESPONSE on the global IP](evidence/screenshots/ts1-global-ip-without-load-balancer.png)](evidence/screenshots/ts1-global-ip-without-load-balancer.png)

**Investigation.**
1. `kubectl get crd | grep multicluster` returned nothing: the MCI CRDs were never installed in the config cluster.
2. `gcloud container fleet ingress describe`: feature `OK – Ready to use`, but **both memberships
   `ERROR – Lost connection`**. Multi-cluster *Services* on the same memberships was `OK`.
3. The MCI service agent already had `roles/container.admin`, so it was not a missing permission.
4. Disabling and re-enabling the feature returned "controller started" but the state went back to `Lost connection`.
5. Suspected registration method (Terraform created memberships through the GKE Hub API). Unregistered both
   and re-registered with `gcloud container fleet memberships register --enable-workload-identity`;
   re-enabled MCI and polled for 10 minutes. No change.
6. Checked the multi-cluster Gateway controller, which runs from the same fleet ingress feature:
   `kubectl get gatewayclass` listed only single-cluster classes (no `-mc` classes), so the fleet
   ingress controller never reached either cluster.

**Root cause.** Not determined within the time box. The evidence points to the Google-hosted fleet
ingress controller being unable to connect to these clusters (both MCI and multi-cluster Gateway
affected, while MCS, IAM and the fleet registration were healthy). Areas I would check next: a support
case with the feature state, the private-cluster control-plane endpoint / authorized networks
interaction, and whether the free-trial billing account limits the MCI/GKE Enterprise standalone SKU.

**Fix / workaround.** Time-boxed at about 45 minutes. Deployed the single-cluster GKE Ingress fallback on
`gke-primary` with the same reserved global IP (`SINGLE_CLUSTER=1 ./scripts/02-deploy-apps.sh`).
Both clusters still run both applications; the gap is automatic cross-cluster failover at the load balancer.
An alternative that does not depend on the fleet controller is a Terraform-managed global load balancer
with standalone NEGs from both clusters (documented in [design-decisions.md](design-decisions.md)).

**Verification.** Endpoint returned HTTP 200 about 5 minutes after the Ingress was created
([02](evidence/screenshots/02-app-endpoint-browser.png), [03](evidence/screenshots/03-load-balancers.png)).
Raw output: [ts1-mci-lost-connection.txt](evidence/logs/ts1-mci-lost-connection.txt).

---

## 2. 404s logged as exceptions and returned as 500

**Symptom.** The top group in Error Reporting was `NotFound: 404 Not Found` (372 hits in 14 minutes)
([screenshot](evidence/screenshots/07-error-reporting.png)). `curl http://136.68.80.42/does-not-exist`
returned **500**.

[![Error Reporting: NotFound 404 group and the sink configuration error](evidence/screenshots/07-error-reporting.png)](evidence/screenshots/07-error-reporting.png)

*Error Reporting: the top group (`NotFound: 404`) exposed this issue; the last group (sink configuration error) led to issue #4.*

**Investigation.** The stack trace ended in `werkzeug/routing/map.py (match)`, which is Flask failing to match a
route, not an application crash. In `main.py`, `@app.errorhandler(Exception)` catches **every**
exception, including werkzeug `HTTPException`s such as `NotFound`.

**Root cause.** The catch-all error handler turned client errors (404/405) into logged server errors
(500). That inflated the 5xx rate in dashboards and SLO queries and added noise to Error Reporting.

**Fix** (commit `93fce98`, both apps):
```python
from werkzeug.exceptions import HTTPException

@app.errorhandler(Exception)
def _unhandled(exc):
    if isinstance(exc, HTTPException):  # 404/405 are client errors, not crashes
        return exc
    ...
```
While rolling it out, `docker push` from Cloud Shell to Artifact Registry failed repeatedly
(`connection refused`) and the old image stayed deployed. Builds were moved to **Cloud Build**
(about 36 s per image), now the default in `scripts/01-build-and-push.sh`.

**Verification.**
* `curl .../does-not-exist` returns **404**, and `/` reports `version: 93fce98`.
* BigQuery `04_top_failing_endpoints.sql`: `/does-not-exist` status **500 last seen 17:40:19 UTC**,
  status **404 first seen 17:40:36 UTC**.
* Grafana panel 1: app-a error rate drops from about 22% to about 12% at 11:40 CST
  ([screenshot](evidence/screenshots/04-grafana-dashboard-top.png)).

[![Grafana: error rate drops after the fix](evidence/screenshots/04-grafana-dashboard-top.png)](evidence/screenshots/04-grafana-dashboard-top.png)

Raw output: [ts2-404-reported-as-500.txt](evidence/logs/ts2-404-reported-as-500.txt).

---

## 3. Every deploy caused minutes of 502s

**Symptom.** Right after a deploy, `curl` returned `502` and HTML instead of JSON. The deploy output
showed `service/app-a configured` **twice** in one run (once in the base step, once in the fallback step).

**Investigation.** Compared the two manifests that declare the same Services: the base Services had
no annotations, while `k8s/single-cluster/ingress.yaml` re-declared them **with**
`cloud.google.com/neg` and `cloud.google.com/backend-config`.

**Root cause.** Each deploy first **removed** the NEG/BackendConfig annotations (base apply), then
**added** them back (fallback apply). The ingress controller tore down and rebuilt the NEG backends
and health checks, giving 502s until the endpoints were healthy again. This is visible as the dip in
the Grafana *Traffic split* panel at about 11:45.

**Fix** (commit `b475db8`). Annotations moved into the base Services (single source of truth);
the fallback file now contains only the Ingress.

**Verification.** The next deploy printed only `ingress.networking.k8s.io/web-ingress-single unchanged`
in the fallback step, and `curl` returned the new version and correct status codes immediately.
Raw output: [ts3-deploy-caused-502s.txt](evidence/logs/ts3-deploy-caused-502s.txt).

---

## 4. BigQuery log sink silently dropped 2,283 log rows

**Symptom.** Error Reporting showed *"Cloud Logging sink configuration error in srini-gke-mc-1203, sink
sink-cluster-lo…"*, and `bq ls cluster_logs` listed an unexpected table: **`export_errors`**.

**Investigation.**
1. `SELECT * FROM cluster_logs.export_errors` showed the rejected log entries and the reason:
   ```
   resource: k8s_container  namespace: gmp-system  container: prometheus
   jsonPayload.ts = "2026-12-04T18:10:15.801Z"
   schemaErrorDetail: Cannot convert value to floating point (bad value): 2026-12-04T18:10:15.801Z
   ```
2. Grouped the errors by source:

   | namespace | container | error | rejected rows |
   |---|---|---|---|
   | gmp-system | prometheus | Cannot convert value to floating point | 1,752 |
   | kube-system | install-cni | invalid_schema | 232 |
   | gmp-system | operator | invalid_schema | 182 |
   | gmp-system | config-reloader | Cannot convert value to floating point | 84 |
   | gmp-system | operator | Cannot convert value to floating point | 33 |

   **Total 2,283**: about 90% Managed Prometheus (`gmp-system`), about 10% `install-cni`.

**Root cause.** The cluster sink wrote stderr from all system containers into **one** partitioned
table (`cluster_logs.stderr`). BigQuery fixes a column's type the first time it sees the field: another
component logged `ts` as a Unix number, so `jsonPayload.ts` became **FLOAT**. Managed Prometheus logs
`ts` as an ISO-8601 string, which cannot be converted, so the **whole row** was rejected and diverted to
`export_errors`. The data stayed in Cloud Logging but was missing from BigQuery analysis.

**Fix** (`terraform/observability.tf`):
```hcl
OR (resource.type="k8s_container"
    AND resource.labels.namespace_name=("kube-system" OR "gke-mcs")   # gmp-system removed
    AND resource.labels.container_name!="install-cni")
```
Applied at 18:22 UTC with `gcloud logging sinks update ... --log-filter=...`, because at that moment
`terraform apply -target` failed on an unrelated disabled API (see 5.4). The Terraform code holds the same
filter, so code and live state match.

**Verification.**

| before_fix (< 18:22 UTC) | after_fix (≥ 18:23 UTC) |
|---|---|
| 2,369 | 5 |

All 5 were `gmp-system/prometheus` entries at 18:25:42, inside the filter propagation window.
`SELECT COUNT(*) FROM export_errors WHERE timestamp >= '2026-12-04 18:30:00'` returns **0**.

**Prevention / longer term.**
* Keep one sink (and dataset) per log *schema family* rather than mixing heterogeneous system components.
* Alert on the `export_errors` table, or on Cloud Logging's sink error metric, so silent drops are noticed.
* Use **BigQuery Log Analytics** (a linked dataset on a log bucket), which stores payloads as a JSON
  column, so per-field type conflicts cannot happen.

Raw output: [ts4-bigquery-sink-schema-conflict.txt](evidence/logs/ts4-bigquery-sink-schema-conflict.txt).

---

## 5. Smaller issues hit during setup

| # | Symptom | Cause | Fix |
|---|---|---|---|
| 5.1 | `terraform plan`: `"account_id" ("app-a") must be between 6 and 30 characters` | Service account IDs must be 6–30 characters | Renamed to `app-a-sa` / `app-b-sa` (Terraform and KSA annotations) |
| 5.2 | `apply`: `Cloud Billing API has not been used in project project-bf7e…` | ADC quota project (Cloud Shell's default project) lacked the APIs Terraform calls | Enabled those APIs on the quota project |
| 5.3 | `terraform: command not found` in Cloud Shell | Terraform no longer preinstalled | Installed 1.9.8 into `~/bin` (see setup guide) |
| 5.4 | `terraform apply`: `Service Usage API has not been used in project srini-gke-mc-1203` | New Cloud Shell session used the project itself as quota project; Service Usage was not enabled | `gcloud services enable serviceusage.googleapis.com`; added to `project.tf` |
| 5.5 | `git push` rejected: `refusing to allow a Personal Access Token to create or update workflow ... without workflow scope` | Repo contains a GitHub Actions workflow | Added the `workflow` scope to the token |
| 5.6 | Fixes "pushed" but GitHub unchanged | `git commit` failed silently: no `user.name` / `user.email` in Cloud Shell | `git config --global user.name/user.email` |
| 5.7 | `./scripts/...: Permission denied` | Executable bit lost when the zip was uploaded | `chmod +x scripts/*.sh`, committed |
| 5.8 | Grafana Cloud: *Failed to install plugin* (BigQuery) | New stack still provisioning | Retried a minute later; installed ([screenshot](evidence/screenshots/ts5-grafana-plugin-install-failed.png)) |
| 5.9 | HPA load test from Cloud Shell did not move CPU (about 15%) | Cloud Armor rule throttles a single client IP to 600 req/min | Generate load inside the cluster (`scripts/04-hpa-load-test.sh`) |
| 5.10 | `kubectl exec ... -- kill 1`: `"kill": executable file not found` | `kill` is a shell builtin in `python:3.12-slim` | `kubectl exec ... -- sh -c 'kill -TERM 1'` |

---

## Quick diagnostics reference

```bash
# Load balancer backend health (single-cluster Ingress)
kubectl -n web-apps describe ingress web-ingress-single | tail -20
gcloud compute backend-services list
gcloud compute backend-services get-health <name> --global

# Fleet / multi-cluster features
gcloud container fleet memberships list
gcloud container fleet ingress describe
gcloud container fleet multi-cluster-services describe

# Log sink health
gcloud logging sinks describe sink-cluster-logs-to-bq --format="value(filter,writerIdentity)"
bq query --use_legacy_sql=false 'SELECT COUNT(*) FROM `<project>.cluster_logs.export_errors` WHERE timestamp > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 HOUR)'

# Workload Identity check (prints the GSA the pod runs as)
kubectl -n web-apps run wi-test --rm -it --image=google/cloud-sdk:slim \
  --overrides='{"spec":{"serviceAccountName":"app-a"}}' -- gcloud auth list
```
