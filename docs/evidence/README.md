# Assessment evidence

Captured on 2026-12-03/04 from project `srini-gke-mc-1203` (clusters `gke-primary` us-central1-b and
`gke-secondary` us-east1-b, global IP `136.68.80.42`). Times in screenshots are US Central (CST, UTC-6);
BigQuery timestamps are UTC.

Requirement-by-requirement coverage of the whole brief: [requirement-coverage.md](../requirement-coverage.md)

## Assessment item → evidence

| Assessment item | Evidence |
|---|---|
| Working cluster with accessible application endpoint | [01](screenshots/01-gke-clusters.png), [01b](screenshots/01b-private-nodes-no-public-ip.png), [02](screenshots/02-app-endpoint-browser.png), [03](screenshots/03-load-balancers.png), [logs/01-curl-endpoints.txt](logs/01-curl-endpoints.txt) |
| Screenshot or export of Grafana dashboard | [04](screenshots/04-grafana-dashboard-top.png), [04b](screenshots/04b-grafana-dashboard-bottom.png) (+ 04c–04h); dashboard definition [observability/grafana/dashboard.json](../../observability/grafana/dashboard.json) |
| Sample BigQuery queries demonstrating log analysis | [05](screenshots/05-bigquery-console-latency-query.png), [05b](screenshots/05b-bigquery-results-page2.png), [05c](screenshots/05c-bigquery-results-page3.png); 10 queries in [observability/bigquery](../../observability/bigquery), results in [bigquery/](bigquery) |
| Troubleshooting scenario | [docs/troubleshooting.md](../troubleshooting.md) with raw output in `logs/ts*.txt` |

---

## 1. Platform and endpoint

### 01 – GKE clusters

[![01-gke-clusters.png](screenshots/01-gke-clusters.png)](screenshots/01-gke-clusters.png)

Both clusters created by Terraform are **healthy** and **up to date**: `gke-primary` (us-central1-b) and
`gke-secondary` (us-east1-b), both members of the `srini-gke-mc-1203` fleet, labelled
`cluster-role: primary/secondary`.

### 01b – Private nodes

[![01b-private-nodes-no-public-ip.png](screenshots/01b-private-nodes-no-public-ip.png)](screenshots/01b-private-nodes-no-public-ip.png)

Cloud Monitoring VM inventory: four nodes (two per cluster) with **private IPs only** (10.10.x.x,
10.11.x.x) and an empty *Public IP* column — nodes reach the internet through Cloud NAT and Google APIs
through Private Google Access.

### 02 – Application endpoint

[![02-app-endpoint-browser.png](screenshots/02-app-endpoint-browser.png)](screenshots/02-app-endpoint-browser.png)

`http://136.68.80.42/` served by app-a in `gke-primary`. `secret_loaded: true` proves the pod read
Secret Manager through Workload Identity (no key file); `version: 93fce98` is the build with the 404 fix.
"Not secure" because the endpoint is plain HTTP — HTTPS needs a domain (`domain_name` in Terraform).
More responses (app-b, `/api/checkout` publishing to Pub/Sub) in [logs/01-curl-endpoints.txt](logs/01-curl-endpoints.txt).

### 03 – Load balancers

[![03-load-balancers.png](screenshots/03-load-balancers.png)](screenshots/03-load-balancers.png)

* **External Application LB (HTTP)** created by the GKE Ingress: 2 backend services (app-a, app-b) on
  **network endpoint groups** (container-native load balancing), all healthy.
* **Two internal passthrough LBs** (`app-b-internal`, one per region) for east-west traffic inside the VPC.

## 2. Grafana dashboard (Grafana Cloud)

### 04 / 04b – Final dashboard

[![04-grafana-dashboard-top.png](screenshots/04-grafana-dashboard-top.png)](screenshots/04-grafana-dashboard-top.png)
[![04b-grafana-dashboard-bottom.png](screenshots/04b-grafana-dashboard-bottom.png)](screenshots/04b-grafana-dashboard-bottom.png)

All 12 panels with live data (last 3 h, taken 14:11 CST after the tests):

| Panel | Source | What it shows |
|---|---|---|
| 1. Application error rate | BigQuery `app_logs.stdout` | app-a falls from ~22% to ~12% at **11:40** = the 404 fix ([ts2](logs/ts2-404-reported-as-500.txt)); remaining errors are the deliberate `/api/error` calls |
| 2. Pod restart counts by namespace | Cloud Monitoring `kubernetes.io/container/restart_count` | `web-apps` bar at 13:50 from the restart demo |
| 3. Latency p50/p95/p99 | BigQuery `APPROX_QUANTILES` | p50 ≈ 25 ms, p95 ≈ 400 ms (`/api/slow`); spike to ~1.1 s at 14:02 = HPA load test |
| 4a. CPU / 4b. Memory | Cloud Monitoring | CPU spike to 2.7 cores and memory to 696 MiB on gke-primary/app-a during the HPA test |
| Traffic split | BigQuery | Requests/min per cluster; peak 1.32 K during the load test; dip at ~11:45 = deploy-induced 502s ([ts3](logs/ts3-deploy-caused-502s.txt)) |
| Top failing endpoints | BigQuery | `/does-not-exist` **500 last seen 11:40:19**, then **404** — before/after of the fix |
| Restart / scaling events | BigQuery `cluster_logs.events` | `SuccessfulRescale` and `Killing` events at 14:07 (HPA scale-down after the test) |

### 04c / 04d – Data sources

[![04c-grafana-datasources.png](screenshots/04c-grafana-datasources.png)](screenshots/04c-grafana-datasources.png)
[![04d-grafana-bigquery-datasource-ok.png](screenshots/04d-grafana-bigquery-datasource-ok.png)](screenshots/04d-grafana-bigquery-datasource-ok.png)

Google BigQuery and Google Cloud Monitoring data sources, authenticated with the read-only
`grafana-reader` service account (`bigquery.dataViewer`, `bigquery.jobUser`, `monitoring.viewer`).

### 04e / 04f – Restart demo

[![04e-grafana-restart-demo-top.png](screenshots/04e-grafana-restart-demo-top.png)](screenshots/04e-grafana-restart-demo-top.png)
[![04f-grafana-restart-demo-bottom.png](screenshots/04f-grafana-restart-demo-bottom.png)](screenshots/04f-grafana-restart-demo-bottom.png)

After stopping one app-b container per cluster: *Pod restarts (range)* = **2**, `web-apps` bar in panel 2,
and the events table shows the HPA reacting (`SuccessfulRescale` 13:49:58 up, 13:52:09 down).
Details: [logs/03-pod-restart-demo.txt](logs/03-pod-restart-demo.txt).

### 04g / 04h – First import

[![04g-grafana-initial-top.png](screenshots/04g-grafana-initial-top.png)](screenshots/04g-grafana-initial-top.png)
[![04h-grafana-initial-bottom.png](screenshots/04h-grafana-initial-bottom.png)](screenshots/04h-grafana-initial-bottom.png)

Dashboard right after import (13:29 CST), before the demos.

## 3. BigQuery log analysis

### 05 / 05b / 05c – Latency query in the BigQuery console

[![05-bigquery-console-latency-query.png](screenshots/05-bigquery-console-latency-query.png)](screenshots/05-bigquery-console-latency-query.png)
[![05b-bigquery-results-page2.png](screenshots/05b-bigquery-results-page2.png)](screenshots/05b-bigquery-results-page2.png)
[![05c-bigquery-results-page3.png](screenshots/05c-bigquery-results-page3.png)](screenshots/05c-bigquery-results-page3.png)

`observability/bigquery/02_latency_percentiles.sql` against `app_logs.stdout`, 5-minute buckets over 6 h.
Steady state: app-a p50 ≈ 25 ms / p95 ≈ 400 ms, app-b p50 < 35 ms / p95 ≈ 111–118 ms (Pub/Sub publish).
Row 3 (**20:00 UTC**) is the HPA load test: app-a **3,640 requests, p50 1,000.7 ms** — the 1-second
`/api/cpu` calls — back to normal in the next bucket.

CSV output of all 10 sample queries (from `scripts/06-run-bq-queries.sh`) is in [bigquery/](bigquery).

## 4. Tracing, errors, autoscaling

### 06 / 06b – Cloud Trace

[![06-cloud-trace-waterfall.png](screenshots/06-cloud-trace-waterfall.png)](screenshots/06-cloud-trace-waterfall.png)
[![06b-cloud-trace-explorer.png](screenshots/06b-cloud-trace-explorer.png)](screenshots/06b-cloud-trace-explorer.png)

One trace across both services: `GET /api/checkout` (app-a) → `POST` → `POST /app-b/orders` (app-b),
1.888 s total, 1.761 s inside app-b (the first Pub/Sub publish on a new pod). The explorer shows span
counts per endpoint and 14.8% error spans (simulated failures).

### 07 – Error Reporting

[![07-error-reporting.png](screenshots/07-error-reporting.png)](screenshots/07-error-reporting.png)

Automatic grouping of exceptions from JSON logs with stack traces. The top group,
`NotFound: 404 Not Found` (372 hits), exposed the bug in [ts2](logs/ts2-404-reported-as-500.txt); the
last group (*Cloud Logging sink configuration error*) led to [ts4](logs/ts4-bigquery-sink-schema-conflict.txt).

### HPA – [logs/02-hpa-scaling.txt](logs/02-hpa-scaling.txt)
app-a scaled **2 → 4 → 6** (maxReplicas) within about a minute of load starting; CPU then levelled at
~490% of the 100m request, i.e. each pod at its 500m limit (throttled).

## Troubleshooting screenshots
* [ts1-global-ip-without-load-balancer.png](screenshots/ts1-global-ip-without-load-balancer.png) – `ERR_EMPTY_RESPONSE` while Multi-cluster Ingress could not
  create the load balancer ([ts1](logs/ts1-mci-lost-connection.txt)).
* [ts5-grafana-plugin-install-failed.png](screenshots/ts5-grafana-plugin-install-failed.png) – first BigQuery plugin install on the new Grafana Cloud stack
  failed; it succeeded on retry a minute later.

[![ts1-global-ip-without-load-balancer.png](screenshots/ts1-global-ip-without-load-balancer.png)](screenshots/ts1-global-ip-without-load-balancer.png)

[![ts5-grafana-plugin-install-failed.png](screenshots/ts5-grafana-plugin-install-failed.png)](screenshots/ts5-grafana-plugin-install-failed.png)
