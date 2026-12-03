#!/usr/bin/env bash
# Build both images (linux/amd64) and push them to Artifact Registry.
# Works in Cloud Shell (Docker is preinstalled). Set USE_CLOUD_BUILD=1 to build remotely instead.
source "$(dirname "$0")/common.sh"

REG_HOST="${REGISTRY%%/*}"
gcloud auth configure-docker "$REG_HOST" --quiet

for app in app-a app-b; do
  image="$REGISTRY/$app:$TAG"
  log "Building $image"
  if [[ "${USE_CLOUD_BUILD:-0}" == "1" ]]; then
    gcloud builds submit "$ROOT/apps/$app" --tag "$image" --project "$PROJECT_ID"
  else
    docker build --platform linux/amd64 -t "$image" "$ROOT/apps/$app"
    docker push "$image"
  fi
done

echo "$TAG" > "$ROOT/.last-tag"
log "Pushed tag $TAG"
