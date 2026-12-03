# BigQuery log analytics

## Datasets and tables

Log sinks (Terraform `observability.tf`) use **partitioned tables**: one table per log name,
partitioned by day on `timestamp`. Tables appear only after the first matching log arrives.

| Dataset | Sink filter | Main tables |
|---|---|---|
| `app_logs` | `resource.type="k8s_container" AND namespace_name="web-apps"` | `stdout` (JSON app logs), `stderr` (gunicorn) |
| `cluster_logs` | `k8s_cluster`, `k8s_node`, `k8s_control_plane_component`, `log_id("events")`, system namespaces | `events`, `cloudaudit_googleapis_com_activity`, `container_googleapis_com_apiserver`, `kubelet`, … |
| `lb_logs` | `resource.type="http_load_balancer"` | `requests` |

## Schema of `app_logs.stdout` (columns used by the dashboard)

| Column | Type | Meaning |
|---|---|---|
| `timestamp` | TIMESTAMP | Partitioning column |
| `severity` | STRING | INFO / WARNING / ERROR (lifted from the JSON `severity` field) |
| `trace` | STRING | `projects/<p>/traces/<id>` – links the row to Cloud Trace |
| `resource.labels.cluster_name` | STRING | gke-primary / gke-secondary |
| `resource.labels.namespace_name`, `pod_name`, `container_name` | STRING | Kubernetes identity |
| `jsonPayload.app` | STRING | app-a / app-b |
| `jsonPayload.log_type` | STRING | `access`, `exception`, `business_event` |
| `jsonPayload.http_method`, `jsonPayload.path` | STRING | Request line |
| `jsonPayload.status` | FLOAT | HTTP status (JSON numbers arrive as FLOAT → `CAST(... AS INT64)`) |
| `jsonPayload.latency_ms` | FLOAT | Server-side latency |
| `jsonPayload.message` | STRING | Message or full stack trace |

Inspect the real schema any time:

```bash
bq show --schema --format=prettyjson ${PROJECT_ID}:app_logs.stdout | head -80
```

Naming rules worth knowing:

* JSON keys are **lower-cased** in BigQuery (`involvedObject` → `involvedobject`).
* A top-level payload with an `@type` gets a typed column name, which is why LB logs are in
  `jsonpayload_type_loadbalancerlogentry` instead of `jsonPayload`.

## Sample queries

All in [`observability/bigquery/`](../observability/bigquery). Replace `PROJECT_ID`, or run all of
them and save CSV evidence with `scripts/06-run-bq-queries.sh`.

| File | Question it answers |
|---|---|
| `01_error_rate_over_time.sql` | 5xx rate per 5 min, by app and cluster |
| `02_latency_percentiles.sql` | p50 / p95 / p99 latency per app |
| `03_traffic_split_by_cluster.sql` | How MCI spreads traffic; proves failover |
| `04_top_failing_endpoints.sql` | Which paths fail, how often, on how many pods |
| `05_exceptions_with_traces.sql` | Exceptions with the trace ID for drill-down |
| `06_pod_restarts_from_events.sql` | BackOff / Killing / Unhealthy events per namespace |
| `07_hpa_scaling_events.sql` | HPA scale-up / scale-down decisions |
| `08_lb_status_and_waf.sql` | Edge status codes and Cloud Armor outcomes |
| `09_control_plane_audit.sql` | Who changed what in the clusters |
| `10_slo_availability.sql` | Daily availability SLI vs a 99.5% target |

## Grafana versions of the queries

The dashboard uses the same SQL with Grafana macros:

```sql
SELECT TIMESTAMP_SECONDS(60*DIV(UNIX_SECONDS(timestamp),60)) AS time,
       CONCAT(jsonPayload.app,' @ ',resource.labels.cluster_name) AS metric,
       ROUND(100*SAFE_DIVIDE(COUNTIF(CAST(jsonPayload.status AS INT64) >= 500),COUNT(*)),2) AS error_rate
FROM `${project}.app_logs.stdout`
WHERE $__timeFilter(timestamp)
  AND jsonPayload.log_type = 'access' AND jsonPayload.app IN (${app:singlequote})
GROUP BY time, metric ORDER BY time
```

`$__timeFilter(timestamp)` limits the scan to the dashboard time range, so only the needed
partitions are read (cheap, well inside the 1 TB/month free query tier).
