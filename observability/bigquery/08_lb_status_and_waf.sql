-- Edge view from the global load balancer logs: status codes, backend that served,
-- and Cloud Armor outcome. LB log payloads carry an @type, so BigQuery names the
-- column jsonpayload_type_loadbalancerlogentry (check the table schema if it differs).
SELECT
  TIMESTAMP_TRUNC(timestamp, MINUTE)                                          AS minute,
  httpRequest.status                                                          AS status,
  jsonpayload_type_loadbalancerlogentry.statusdetails                         AS status_details,
  jsonpayload_type_loadbalancerlogentry.enforcedsecuritypolicy.outcome        AS armor_outcome,
  resource.labels.backend_service_name                                        AS backend_service,
  COUNT(*)                                                                    AS requests
FROM `PROJECT_ID.lb_logs.requests`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 6 HOUR)
GROUP BY minute, status, status_details, armor_outcome, backend_service
ORDER BY minute DESC, requests DESC;
