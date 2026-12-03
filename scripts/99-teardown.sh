#!/usr/bin/env bash
# Delete everything to stop charges. Ingress first so the LB/NEGs are cleaned up by GKE.
source "$(dirname "$0")/common.sh"
kubectl --context "$CTX_PRIMARY" -n web-apps delete mci --all --ignore-not-found || true
kubectl --context "$CTX_PRIMARY" -n web-apps delete mcs --all --ignore-not-found || true
kubectl --context "$CTX_PRIMARY" -n web-apps delete ingress --all --ignore-not-found || true
echo "Waiting 3 minutes for load balancer resources to be released..."
sleep 180
terraform -chdir="$TF_DIR" destroy
