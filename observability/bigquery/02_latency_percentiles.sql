-- p50 / p95 / p99 request latency (ms) per app, per 5 minutes.
SELECT
  TIMESTAMP_SECONDS(300 * DIV(UNIX_SECONDS(timestamp), 300)) AS bucket,
  jsonPayload.app                                             AS app,
  COUNT(*)                                                    AS requests,
  APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(50)]   AS p50_ms,
  APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(95)]   AS p95_ms,
  APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(99)]   AS p99_ms
FROM `PROJECT_ID.app_logs.stdout`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 6 HOUR)
  AND jsonPayload.log_type = 'access'
GROUP BY bucket, app
ORDER BY bucket DESC, app;
