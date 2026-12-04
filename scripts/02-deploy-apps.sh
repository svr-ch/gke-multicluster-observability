#!/usr/bin/env bash
# Deploy both apps to both clusters, then the multi-cluster ingress to the config cluster.
source "$(dirname "$0")/common.sh"
TAG="$(cat "$ROOT/.last-tag" 2>/dev/null || echo "$TAG")"

log "Fetching credentials"
gcloud container clusters get-credentials gke-primary   --location "$PRIMARY_LOCATION"   --project "$PROJECT_ID"
gcloud container clusters get-credentials gke-secondary --location "$SECONDARY_LOCATION" --project "$PROJECT_ID"

# Render placeholders into a build directory (git-ignored)
BUILD="$ROOT/.build/k8s"
rm -rf "$BUILD" && mkdir -p "$BUILD" && cp -r "$ROOT/k8s/." "$BUILD/"
find "$BUILD" -name '*.yaml' -print0 | xargs -0 sed -i \
  -e "s|__PROJECT_ID__|$PROJECT_ID|g" \
  -e "s|__REGISTRY__|$REGISTRY|g" \
  -e "s|__TAG__|$TAG|g" \
  -e "s|__GLOBAL_IP__|$GLOBAL_IP|g" \
  -e "s|__PRIMARY_REGION__|$PRIMARY_REGION|g" \
  -e "s|__SECONDARY_REGION__|$SECONDARY_REGION|g"

log "Deploying to gke-primary"
kubectl --context "$CTX_PRIMARY" apply -k "$BUILD/overlays/primary"
log "Deploying to gke-secondary"
kubectl --context "$CTX_SECONDARY" apply -k "$BUILD/overlays/secondary"

for ctx in "$CTX_PRIMARY" "$CTX_SECONDARY"; do
  kubectl --context "$ctx" -n web-apps rollout status deploy/app-a --timeout=300s
  kubectl --context "$ctx" -n web-apps rollout status deploy/app-b --timeout=300s
done

if [[ "${SINGLE_CLUSTER:-0}" == "1" ]]; then
  log "Applying single-cluster Ingress fallback (gke-primary only)"
  kubectl --context "$CTX_PRIMARY" apply -f "$BUILD/single-cluster/ingress.yaml"
else
  log "Applying MultiClusterService + MultiClusterIngress to the config cluster"
  kubectl --context "$CTX_PRIMARY" apply -f "$BUILD/multicluster/multicluster.yaml"
fi

if [[ "${SINGLE_CLUSTER:-0}" == "1" ]]; then
  CHECK="kubectl --context $CTX_PRIMARY -n web-apps describe ingress web-ingress-single"
else
  CHECK="kubectl --context $CTX_PRIMARY -n web-apps describe mci web-ingress"
fi
cat <<MSG

Done. The load balancer takes 5-10 minutes to program the first time.
  $CHECK
  curl -s http://$GLOBAL_IP/ | jq
  curl -s http://$GLOBAL_IP/app-b/ | jq
MSG
