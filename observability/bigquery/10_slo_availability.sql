-- Daily availability SLI per app (non-5xx / total) vs a 99.5% target.
SELECT
  DATE(timestamp)                                                        AS day,
  jsonPayload.app                                                        AS app,
  COUNT(*)                                                               AS requests,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(CAST(jsonPayload.status AS INT64) < 500), COUNT(*)), 3) AS availability_pct,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(CAST(jsonPayload.status AS INT64) < 500), COUNT(*)), 3) >= 99.5 AS meets_slo
FROM `PROJECT_ID.app_logs.stdout`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 7 DAY)
  AND jsonPayload.log_type = 'access'
GROUP BY day, app
ORDER BY day DESC, app;
