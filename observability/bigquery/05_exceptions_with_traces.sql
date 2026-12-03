-- Application exceptions (the same entries Error Reporting groups), with the
-- Cloud Trace ID so you can jump from a log line straight to the distributed trace.
SELECT
  timestamp,
  jsonPayload.app                                          AS app,
  resource.labels.cluster_name                             AS cluster,
  resource.labels.pod_name                                 AS pod,
  jsonPayload.path                                         AS path,
  SPLIT(jsonPayload.message, '\n')[SAFE_OFFSET(ARRAY_LENGTH(SPLIT(jsonPayload.message, '\n')) - 2)] AS exception_line,
  trace
FROM `PROJECT_ID.app_logs.stdout`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND jsonPayload.log_type = 'exception'
ORDER BY timestamp DESC
LIMIT 50;
