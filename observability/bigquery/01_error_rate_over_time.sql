-- Application error rate (5xx %) per 5-minute bucket, per app and cluster.
-- Source: container stdout logs exported by sink-app-logs-to-bq.
SELECT
  TIMESTAMP_SECONDS(300 * DIV(UNIX_SECONDS(timestamp), 300))          AS bucket,
  jsonPayload.app                                                      AS app,
  resource.labels.cluster_name                                         AS cluster,
  COUNT(*)                                                             AS requests,
  COUNTIF(CAST(jsonPayload.status AS INT64) >= 500)                    AS errors_5xx,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(CAST(jsonPayload.status AS INT64) >= 500), COUNT(*)), 2) AS error_rate_pct
FROM `PROJECT_ID.app_logs.stdout`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 6 HOUR)
  AND jsonPayload.log_type = 'access'
GROUP BY bucket, app, cluster
ORDER BY bucket DESC, app, cluster;
