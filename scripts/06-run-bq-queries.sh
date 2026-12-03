#!/usr/bin/env bash
# Run every sample query and save results as CSV under docs/evidence/bigquery/ (assessment evidence).
source "$(dirname "$0")/common.sh"
OUT="$ROOT/docs/evidence/bigquery"; mkdir -p "$OUT"
for f in "$ROOT"/observability/bigquery/*.sql; do
  name="$(basename "$f" .sql)"
  log "$name"
  sed "s/PROJECT_ID/$PROJECT_ID/g" "$f" \
    | bq query --project_id="$PROJECT_ID" --use_legacy_sql=false --format=csv --max_rows=50 \
    > "$OUT/$name.csv" || echo "  (failed - table may not exist yet; see docs/troubleshooting.md)"
  head -5 "$OUT/$name.csv" || true
done
