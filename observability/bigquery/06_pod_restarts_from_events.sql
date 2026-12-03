-- Pod restarts / crash loops by namespace, from Kubernetes events exported by
-- sink-cluster-logs-to-bq. (The Grafana panel uses the exact Cloud Monitoring
-- metric kubernetes.io/container/restart_count; this is the log-based view.)
-- Note: BigQuery lower-cases JSON field names, so involvedObject -> involvedobject.
SELECT
  TIMESTAMP_TRUNC(timestamp, HOUR)              AS hour,
  resource.labels.cluster_name                  AS cluster,
  jsonPayload.involvedobject.namespace          AS namespace,
  jsonPayload.reason                            AS reason,
  COUNT(*)                                      AS events
FROM `PROJECT_ID.cluster_logs.events`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND jsonPayload.reason IN ('BackOff', 'Killing', 'Unhealthy', 'OOMKilling', 'Failed')
GROUP BY hour, cluster, namespace, reason
ORDER BY hour DESC, events DESC;
