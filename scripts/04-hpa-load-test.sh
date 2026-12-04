#!/usr/bin/env bash
# Drive CPU on app-a to demonstrate Horizontal Pod Autoscaling.
# Load is generated INSIDE gke-primary against the app-a Service: load from one
# external IP is throttled by the Cloud Armor rate-limit rule (600 req/min/IP).
# Watch in another tab:  kubectl --context <primary> -n web-apps get hpa app-a -w
source "$(dirname "$0")/common.sh"
DURATION="${DURATION:-240}"
CLIENTS="${CLIENTS:-20}"

kubectl --context "$CTX_PRIMARY" -n default delete pod cpu-load --ignore-not-found >/dev/null
log "Starting $CLIENTS parallel clients against app-a /api/cpu for ${DURATION}s (in-cluster)"
kubectl --context "$CTX_PRIMARY" -n default run cpu-load --image=curlimages/curl:8.10.1 --restart=Never -- \
  sh -c "for i in \$(seq 1 $CLIENTS); do (while true; do curl -s -o /dev/null 'http://app-a.web-apps.svc.cluster.local:8080/api/cpu?seconds=1'; done) & done; sleep $DURATION"

sleep "$DURATION"
kubectl --context "$CTX_PRIMARY" -n web-apps get hpa
kubectl --context "$CTX_PRIMARY" -n default delete pod cpu-load --ignore-not-found
log "Done. The HPA scales back to minReplicas after its 120s stabilization window."
