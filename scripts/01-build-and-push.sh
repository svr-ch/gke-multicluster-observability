#!/usr/bin/env bash
# Build both images (linux/amd64) and push them to Artifact Registry.
# Default: Cloud Build (builds inside Google's network - avoids Cloud Shell
# "connection refused" errors when pushing to *.pkg.dev). USE_CLOUD_BUILD=0 = local Docker.
source "$(dirname "$0")/common.sh"

for app in app-a app-b; do
  image="$REGISTRY/$app:$TAG"
  log "Building $image"
  if [[ "${USE_CLOUD_BUILD:-1}" == "1" ]]; then
    gcloud builds submit "$ROOT/apps/$app" --tag "$image" --project "$PROJECT_ID"
  else
    gcloud auth configure-docker "${REGISTRY%%/*}" --quiet
    docker build --platform linux/amd64 -t "$image" "$ROOT/apps/$app"
    docker push "$image"
  fi
done

echo "$TAG" > "$ROOT/.last-tag"
log "Pushed tag $TAG"
