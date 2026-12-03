-- Horizontal Pod Autoscaler decisions (SuccessfulRescale events).
SELECT
  timestamp,
  resource.labels.cluster_name             AS cluster,
  jsonPayload.involvedobject.name          AS hpa,
  jsonPayload.message                      AS decision
FROM `PROJECT_ID.cluster_logs.events`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND jsonPayload.reason = 'SuccessfulRescale'
ORDER BY timestamp DESC;
