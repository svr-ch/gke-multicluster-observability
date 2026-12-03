-- Endpoints that fail most often, with a sample error message for triage.
SELECT
  jsonPayload.app                                   AS app,
  jsonPayload.path                                  AS path,
  CAST(jsonPayload.status AS INT64)                 AS status,
  COUNT(*)                                          AS hits,
  COUNT(DISTINCT resource.labels.pod_name)          AS pods_affected,
  MIN(timestamp)                                    AS first_seen,
  MAX(timestamp)                                    AS last_seen
FROM `PROJECT_ID.app_logs.stdout`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND jsonPayload.log_type = 'access'
  AND CAST(jsonPayload.status AS INT64) >= 400
GROUP BY app, path, status
ORDER BY hits DESC
LIMIT 20;
