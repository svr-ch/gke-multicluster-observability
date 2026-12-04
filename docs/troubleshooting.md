# Troubleshooting

The assessment asks for **one issue you encountered and how you resolved it**. Write it up in
the template below using your real commands and output. The scenarios after it are the ones
most people hit with this setup; use them for diagnosis, and if one of them is the issue you
actually hit, adapt it with your own evidence.

---

## My troubleshooting scenario (fill in)

**Symptom:** _what you saw (error text, screenshot, HTTP code)_

**Impact:** _what was broken for the user / for the dashboard_

**Investigation:**
1. _command → what it showed_
2. _..._

**Root cause:** _one or two sentences_

**Fix:** _exact change (file + diff or command)_

**Verification:** _how you proved it was fixed_

**Prevention:** _what you changed so it does not happen again (alert, Terraform default, doc)_

---

## Common issues with this setup

### 1. `/app-b/` returns 502 through the global IP while pods are Running

**Symptom:** `curl http://$IP/app-b/` → `502 Server Error`. `kubectl get pods` shows app-b
Running and Ready.

**Investigation**

```bash
kubectl --context <primary> -n web-apps describe mci web-ingress      # look at Status / Events
gcloud compute backend-services list
gcloud compute backend-services get-health <backend-service-for-app-b> --global
```

`get-health` shows `healthState: UNHEALTHY` for every app-b endpoint in both clusters.
`gcloud compute health-checks describe <hc>` shows `requestPath: /`.

**Root cause:** app-b serves everything under `/app-b`, so `/` returns 404. Without a
BackendConfig the load balancer health check probes `/` and marks every pod unhealthy.

**Fix:** a BackendConfig with `healthCheck.requestPath: /app-b/healthz`, attached through the
annotation on the MultiClusterService:

```yaml
annotations:
  cloud.google.com/backend-config: '{"ports": {"8080":"app-b-backendconfig"}}'
```

**Verification:** after 1–2 minutes `get-health` shows `HEALTHY`, and `curl` returns 200.
The LB log query `08_lb_status_and_waf.sql` shows `status_details` changing from
`failed_to_pick_backend` to `response_sent_by_backend`.

### 2. Node pool creation fails with `Quota 'SSD_TOTAL_GB' exceeded`

**Cause:** GKE nodes default to 100 GB `pd-balanced` boot disks, which count against the SSD
quota (small on trial accounts). **Fix:** `disk_type = "pd-standard"`, `disk_size_gb = 30` in
`gke.tf` (already the default here).

### 3. BigQuery: `Not found: Table ...app_logs.stdout` or `Unrecognized name: latency_ms`

**Cause:** sinks create a table, and each `jsonPayload` column, only when the first matching
log arrives. **Fix:** generate traffic (`scripts/03-start-loadgen.sh`) and wait a few minutes.
Also check the sink can write:

```bash
gcloud logging sinks describe sink-app-logs-to-bq      # note writerIdentity
bq show --format=prettyjson app_logs | grep -A3 dataEditor
```

### 4. Grafana BigQuery panel: `Access Denied ... bigquery.jobs.create`

**Cause:** `dataViewer` alone can read tables but cannot run queries. **Fix:** grant
`roles/bigquery.jobUser` to `grafana-reader` (in `iam.tf`). Also set the datasource
**Processing location** to `US`.

### 5. MultiClusterIngress stuck with no VIP / "config membership" errors

```bash
gcloud container fleet memberships list
gcloud container fleet ingress describe
```

**Causes:** the MCI/MCS objects were applied to the secondary cluster (they must go to the
config cluster, `gke-primary`), or the MCI service agent lacks `roles/container.admin`.
**Fix:** apply `k8s/multicluster/` to the primary context; re-run `terraform apply`.

### 6. Pods `ImagePullBackOff`

`kubectl describe pod` → `403 Forbidden` from `*-docker.pkg.dev`. **Cause:** the node service
account lacks `roles/artifactregistry.reader`, or the image was built for ARM (Apple Silicon)
and fails with `exec format error`. **Fix:** role in `iam.tf`; build with
`--platform linux/amd64` (the build script does this).

### 7. App logs show `Could not read secret ... PermissionDenied`

**Cause:** Workload Identity binding missing (KSA annotation ↔ GSA `workloadIdentityUser`), or
the pod started before the binding existed. **Check:**

```bash
kubectl -n web-apps run wi-test --rm -it --image=google/cloud-sdk:slim \
  --overrides='{"spec":{"serviceAccountName":"app-a"}}' -- gcloud auth list
```

It should print `app-a-sa@<project>.iam.gserviceaccount.com`. Then `kubectl rollout restart`.

### 8. Terraform: `quota project` / `SERVICE_DISABLED` errors on fleet resources

Run `gcloud auth application-default set-quota-project <project_id>` after the project
exists, then `terraform apply` again.
