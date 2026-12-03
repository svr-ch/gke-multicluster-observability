# Regenerates dashboard.json. Run: python3 generate_dashboard.py
import json
BQ = {"type": "grafana-bigquery-datasource", "uid": "${ds_bigquery}"}
CM = {"type": "stackdriver", "uid": "${ds_cloudmonitoring}"}
T = "`${project}.app_logs.stdout`"
EV = "`${project}.cluster_logs.events`"
ACCESS = "jsonPayload.log_type = 'access' AND jsonPayload.app IN (${app:singlequote})"

def bq(sql, fmt=0, ref="A"):
    return {"refId": ref, "datasource": BQ, "editorMode": "code", "rawQuery": True,
            "format": fmt, "rawSql": " ".join(sql.split()), "location": "US"}

def cm(metric, group, aligner, reducer="REDUCE_SUM", extra=None, alias="", ref="A"):
    f = ["metric.type", "=", metric]
    if extra:
        f += ["AND"] + extra
    return {"refId": ref, "datasource": CM, "queryType": "timeSeriesList", "aliasBy": alias,
            "timeSeriesList": {"projectName": "${project}", "filters": f, "groupBys": group,
                               "crossSeriesReducer": reducer, "perSeriesAligner": aligner,
                               "alignmentPeriod": "cloud-monitoring-auto", "view": "FULL",
                               "preprocessor": "none"}}

pid = 0
def panel(title, desc, targets, x, y, w=12, h=8, kind="timeseries", unit="short", extra=None):
    global pid; pid += 1
    p = {"id": pid, "type": kind, "title": title, "description": desc,
         "gridPos": {"x": x, "y": y, "w": w, "h": h}, "targets": targets,
         "fieldConfig": {"defaults": {"unit": unit, "custom": {}}, "overrides": []},
         "options": {"legend": {"displayMode": "table", "placement": "right", "calcs": ["mean", "max"]},
                     "tooltip": {"mode": "multi"}}}
    if extra: p.update(extra)
    return p

panels = []
# Row 0: stats
panels.append(panel("Availability (non-5xx %)", "BigQuery: share of requests that were not 5xx in the selected range.",
  [bq(f"SELECT ROUND(100*SAFE_DIVIDE(COUNTIF(CAST(jsonPayload.status AS INT64) < 500), COUNT(*)),3) AS availability FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS}", fmt=1)],
  0, 0, 6, 4, "stat", "percent", {"options": {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": "background"},
  "fieldConfig": {"defaults": {"unit": "percent", "thresholds": {"mode": "absolute", "steps": [
      {"color": "red", "value": None}, {"color": "orange", "value": 99}, {"color": "green", "value": 99.5}]}}, "overrides": []}}))
panels.append(panel("Requests in range", "BigQuery: total access-log lines.",
  [bq(f"SELECT COUNT(*) AS requests FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS}", fmt=1)],
  6, 0, 6, 4, "stat", "short", {"options": {"reduceOptions": {"calcs": ["lastNotNull"]}}}))
panels.append(panel("p95 latency", "BigQuery: 95th percentile latency over the range.",
  [bq(f"SELECT APPROX_QUANTILES(jsonPayload.latency_ms,100)[OFFSET(95)] AS p95 FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS}", fmt=1)],
  12, 0, 6, 4, "stat", "ms", {"options": {"reduceOptions": {"calcs": ["lastNotNull"]}}}))
panels.append(panel("Pod restarts (range)", "Cloud Monitoring: total container restarts in web-apps.",
  [cm("kubernetes.io/container/restart_count", [], "ALIGN_DELTA", extra=["resource.label.namespace_name", "=", "web-apps"])],
  18, 0, 6, 4, "stat", "short", {"options": {"reduceOptions": {"calcs": ["sum"]}}}))

# Required panel 1: error rates (BigQuery)
panels.append(panel("1. Application error rate over time (BigQuery)",
  "5xx responses as % of requests per minute, by app and cluster. Source: app_logs.stdout (Cloud Logging -> BigQuery sink).",
  [bq(f"""SELECT TIMESTAMP_SECONDS(60*DIV(UNIX_SECONDS(timestamp),60)) AS time,
         CONCAT(jsonPayload.app,' @ ',resource.labels.cluster_name) AS metric,
         ROUND(100*SAFE_DIVIDE(COUNTIF(CAST(jsonPayload.status AS INT64) >= 500),COUNT(*)),2) AS error_rate
       FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS}
       GROUP BY time, metric ORDER BY time""")], 0, 4, unit="percent"))
# Required panel 2: pod restarts by namespace (Cloud Monitoring)
panels.append(panel("2. Pod restart counts by namespace",
  "Cloud Monitoring metric kubernetes.io/container/restart_count (delta per interval), summed by namespace across both clusters. BigQuery equivalent: observability/bigquery/06_pod_restarts_from_events.sql",
  [cm("kubernetes.io/container/restart_count", ["resource.label.namespace_name"], "ALIGN_DELTA",
      alias="{{resource.label.namespace_name}}")], 12, 4, kind="timeseries",
  extra={"fieldConfig": {"defaults": {"unit": "short", "custom": {"drawStyle": "bars", "fillOpacity": 60}}, "overrides": []}}))
# Required panel 3: latency percentiles (BigQuery)
panels.append(panel("3. Request latency percentiles p50 / p95 / p99 (BigQuery)",
  "APPROX_QUANTILES over latency_ms emitted by the apps, per minute.",
  [bq(f"""SELECT TIMESTAMP_SECONDS(60*DIV(UNIX_SECONDS(timestamp),60)) AS time,
         APPROX_QUANTILES(jsonPayload.latency_ms,100)[OFFSET(50)] AS p50,
         APPROX_QUANTILES(jsonPayload.latency_ms,100)[OFFSET(95)] AS p95,
         APPROX_QUANTILES(jsonPayload.latency_ms,100)[OFFSET(99)] AS p99
       FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS}
       GROUP BY time ORDER BY time""")], 0, 12, unit="ms"))
# Required panel 4: resource utilization (Cloud Monitoring)
panels.append(panel("4a. CPU utilization trend (cores) by cluster / container",
  "kubernetes.io/container/cpu/core_usage_time rate, namespace web-apps.",
  [cm("kubernetes.io/container/cpu/core_usage_time", ["resource.label.cluster_name", "resource.label.container_name"],
      "ALIGN_RATE", extra=["resource.label.namespace_name", "=", "web-apps"],
      alias="{{resource.label.cluster_name}} / {{resource.label.container_name}}")], 12, 12, unit="short"))
panels.append(panel("4b. Memory utilization trend by cluster / container",
  "kubernetes.io/container/memory/used_bytes (non-evictable), namespace web-apps.",
  [cm("kubernetes.io/container/memory/used_bytes", ["resource.label.cluster_name", "resource.label.container_name"],
      "ALIGN_MEAN", extra=["resource.label.namespace_name", "=", "web-apps", "AND", "metric.label.memory_type", "=", "non-evictable"],
      alias="{{resource.label.cluster_name}} / {{resource.label.container_name}}")], 0, 20, unit="bytes"))
panels.append(panel("Traffic split across clusters (BigQuery)",
  "Requests per minute served by each cluster - shows Multi-cluster Ingress proximity routing and failover.",
  [bq(f"""SELECT TIMESTAMP_SECONDS(60*DIV(UNIX_SECONDS(timestamp),60)) AS time,
         resource.labels.cluster_name AS metric, COUNT(*) AS requests
       FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS}
       GROUP BY time, metric ORDER BY time""")], 12, 20,
  extra={"fieldConfig": {"defaults": {"unit": "short", "custom": {"drawStyle": "bars", "stacking": {"mode": "normal"}, "fillOpacity": 70}}, "overrides": []}}))
panels.append(panel("Top failing endpoints (BigQuery)", "4xx/5xx by app and path.",
  [bq(f"""SELECT jsonPayload.app AS app, jsonPayload.path AS path, CAST(jsonPayload.status AS INT64) AS status,
         COUNT(*) AS hits, MAX(timestamp) AS last_seen
       FROM {T} WHERE $__timeFilter(timestamp) AND {ACCESS} AND CAST(jsonPayload.status AS INT64) >= 400
       GROUP BY app, path, status ORDER BY hits DESC LIMIT 15""", fmt=1)], 0, 28, kind="table"))
panels.append(panel("Restart / scaling events (BigQuery, Kubernetes events)", "From cluster_logs.events.",
  [bq(f"""SELECT timestamp AS time, resource.labels.cluster_name AS cluster,
         jsonPayload.involvedobject.namespace AS namespace, jsonPayload.involvedobject.name AS object,
         jsonPayload.reason AS reason, jsonPayload.message AS message
       FROM {EV} WHERE $__timeFilter(timestamp)
         AND jsonPayload.reason IN ('BackOff','Killing','Unhealthy','OOMKilling','SuccessfulRescale')
       ORDER BY timestamp DESC LIMIT 50""", fmt=1)], 12, 28, kind="table"))

dash = {
  "title": "GKE Multi-cluster Web Apps - Observability",
  "uid": "gke-mc-observability",
  "tags": ["gke", "bigquery", "multi-cluster"],
  "timezone": "browser", "schemaVersion": 39, "version": 1, "refresh": "1m",
  "time": {"from": "now-3h", "to": "now"},
  "templating": {"list": [
    {"name": "ds_bigquery", "label": "BigQuery datasource", "type": "datasource", "query": "grafana-bigquery-datasource"},
    {"name": "ds_cloudmonitoring", "label": "Cloud Monitoring datasource", "type": "datasource", "query": "stackdriver"},
    {"name": "project", "label": "GCP project", "type": "textbox", "query": "YOUR_PROJECT_ID",
     "current": {"text": "YOUR_PROJECT_ID", "value": "YOUR_PROJECT_ID"}},
    {"name": "app", "label": "App", "type": "custom", "query": "app-a,app-b", "multi": True, "includeAll": True,
     "current": {"text": ["All"], "value": ["$__all"]},
     "options": [{"text": "All", "value": "$__all", "selected": True},
                 {"text": "app-a", "value": "app-a", "selected": False},
                 {"text": "app-b", "value": "app-b", "selected": False}]},
  ]},
  "panels": panels,
}
json.dump(dash, open("dashboard.json", "w"), indent=2)
print(len(panels), "panels")
