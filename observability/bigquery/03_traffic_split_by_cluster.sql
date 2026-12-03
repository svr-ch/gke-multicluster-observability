-- How the global load balancer is spreading traffic across the two clusters.
-- Run during scripts/05-failover-test.sh to see gke-primary drop to 0 and gke-secondary take over.
SELECT
  TIMESTAMP_TRUNC(timestamp, MINUTE) AS minute,
  resource.labels.cluster_name       AS cluster,
  jsonPayload.app                    AS app,
  COUNT(*)                           AS requests
FROM `PROJECT_ID.app_logs.stdout`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 2 HOUR)
  AND jsonPayload.log_type = 'access'
GROUP BY minute, cluster, app
ORDER BY minute DESC, cluster, app;
