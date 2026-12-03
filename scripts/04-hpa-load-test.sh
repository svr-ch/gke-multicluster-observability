#!/usr/bin/env bash
# Drive CPU on app-a to show Horizontal Pod Autoscaling (watch with: kubectl get hpa -n web-apps -w)
source "$(dirname "$0")/common.sh"
DURATION="${DURATION:-180}"
log "Hammering http://$GLOBAL_IP/api/cpu for ${DURATION}s with 20 parallel clients"
end=$((SECONDS + DURATION))
for i in $(seq 1 20); do
  ( while (( SECONDS < end )); do curl -s -o /dev/null "http://$GLOBAL_IP/api/cpu?seconds=1"; done ) &
done
wait
kubectl --context "$CTX_PRIMARY" -n web-apps get hpa
kubectl --context "$CTX_SECONDARY" -n web-apps get hpa
