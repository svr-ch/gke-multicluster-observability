#!/usr/bin/env bash
# Shared settings. Reads values from Terraform outputs so nothing is hard-coded.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="$ROOT/terraform"

tf_out() { terraform -chdir="$TF_DIR" output -raw "$1"; }

PROJECT_ID="${PROJECT_ID:-$(tf_out project_id)}"
REGISTRY="${REGISTRY:-$(tf_out artifact_registry)}"
GLOBAL_IP="${GLOBAL_IP:-$(tf_out global_ingress_ip)}"
PRIMARY_REGION="${PRIMARY_REGION:-us-central1}"
SECONDARY_REGION="${SECONDARY_REGION:-us-east1}"
TAG="${TAG:-$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || date +%Y%m%d%H%M)}"

# Cluster -> location, taken from terraform output "clusters"
cluster_location() {
  terraform -chdir="$TF_DIR" output -json clusters | python3 -c "import json,sys;print(json.load(sys.stdin)['$1']['location'])"
}
PRIMARY_LOCATION="$(cluster_location primary)"
SECONDARY_LOCATION="$(cluster_location secondary)"
CTX_PRIMARY="gke_${PROJECT_ID}_${PRIMARY_LOCATION}_gke-primary"
CTX_SECONDARY="gke_${PROJECT_ID}_${SECONDARY_LOCATION}_gke-secondary"

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
