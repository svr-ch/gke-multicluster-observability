#!/usr/bin/env bash
# Run the synthetic traffic generator in the secondary cluster (traffic exits via NAT
# and re-enters through the global LB, so the full path is exercised).
source "$(dirname "$0")/common.sh"
sed "s|__GLOBAL_IP__|$GLOBAL_IP|g" "$ROOT/k8s/tools/loadgen.yaml" | kubectl --context "$CTX_SECONDARY" apply -f -
log "Load generator running. Stop with: kubectl --context $CTX_SECONDARY delete ns loadgen"
