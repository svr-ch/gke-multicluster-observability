-- Who changed what in the clusters (Admin Activity audit logs + control-plane).
SELECT
  timestamp,
  resource.labels.cluster_name                               AS cluster,
  protopayload_auditlog.authenticationInfo.principalEmail    AS principal,
  protopayload_auditlog.methodName                           AS method,
  protopayload_auditlog.resourceName                         AS resource_name
FROM `PROJECT_ID.cluster_logs.cloudaudit_googleapis_com_activity`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND resource.type = 'k8s_cluster'
  AND protopayload_auditlog.methodName NOT LIKE '%.get'
  AND protopayload_auditlog.methodName NOT LIKE '%.list'
  AND protopayload_auditlog.methodName NOT LIKE '%.watch'
ORDER BY timestamp DESC
LIMIT 100;
