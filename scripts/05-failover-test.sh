#!/usr/bin/env bash
# Simulate losing the primary cluster's app-a and watch traffic move to us-east1.
# NOTE: needs the multi-cluster ingress (MCI). With the single-cluster fallback
# (SINGLE_CLUSTER=1) there is no second backend, so this test shows errors, not failover.
source "$(dirname "$0")/common.sh"

probe() {
  for i in $(seq 1 10); do
    curl -s -m 5 "http://$GLOBAL_IP/" | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['cluster'],d['pod'])" 2>/dev/null || echo "error"
    sleep 1
  done | sort | uniq -c
}

log "Before: which cluster answers?"
probe

log "Scaling app-a to 0 in gke-primary (HPA paused by setting minReplicas=0 is not allowed, so we delete the HPA temporarily)"
kubectl --context "$CTX_PRIMARY" -n web-apps delete hpa app-a --ignore-not-found
kubectl --context "$CTX_PRIMARY" -n web-apps scale deploy/app-a --replicas=0
echo "Waiting 60s for LB health checks to mark the primary NEG unhealthy..."
sleep 60

log "During outage: responses should now come from gke-secondary"
probe

log "Restoring primary"
kubectl --context "$CTX_PRIMARY" -n web-apps scale deploy/app-a --replicas=3
bash "$(dirname "$0")/02-deploy-apps.sh" >/dev/null   # re-creates the HPA (add SINGLE_CLUSTER=1 if used)
log "Restored."
