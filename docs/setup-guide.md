# Step-by-step setup guide

Everything below runs in **Google Cloud Shell** (console → `>_` icon). It already has
`gcloud`, `terraform`, `kubectl`, `docker`, `helm` and `bq`, so you install nothing.

Rough budget: two small clusters running for a week cost roughly $40–70 of free-trial credit
(second cluster management fee, 4 small nodes, NAT, LB). **Run `scripts/99-teardown.sh` when
you have your evidence.**

---

## Day 1 – Prerequisites and infrastructure

### 1.1 Get the code into Cloud Shell

```bash
git clone https://github.com/svr-ch/gke-multicluster-observability.git
cd gke-multicluster-observability
```

### 1.2 Log in and find your billing account

```bash
gcloud auth login                       # usually already done in Cloud Shell
gcloud auth application-default login   # credentials Terraform uses
gcloud billing accounts list            # copy the ACCOUNT_ID
```

### 1.3 Check quotas (free-trial accounts are small)

Console → **IAM & Admin → Quotas**. You need, per region: about 4 CPUs (`CPUS`), 2 in-use IPs,
and globally about 8 CPUs (`CPUS_ALL_REGIONS`). The defaults are normally enough for this layout.

### 1.4 Configure and apply Terraform

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
nano terraform.tfvars        # set project_id (globally unique), billing_account, sre_members, alert_email
terraform init
terraform plan -out tfplan
terraform apply tfplan        # ~15-20 minutes (two clusters)
```

> If the first apply stops on a fleet/IAM resource with "does not exist" or "identity pool",
> wait a minute and run `terraform apply` again. Some Google services finish provisioning
> service agents a little after their API is enabled.

When it finishes:

```bash
terraform output
gcloud config set project "$(terraform output -raw project_id)"
cd ..
```

**Evidence to capture:** `terraform output`, and console screenshots of
*Kubernetes Engine → Clusters* (both clusters) and *VPC network → Subnets*.

---

## Day 2 – Build and deploy the two apps

```bash
./scripts/01-build-and-push.sh      # builds app-a and app-b, pushes to Artifact Registry
./scripts/02-deploy-apps.sh         # deploys to both clusters + MultiClusterIngress
```

Check the multi-cluster ingress (the first LB setup takes 5–10 minutes):

```bash
kubectl config get-contexts
kubectl --context gke_<project>_us-central1-b_gke-primary -n web-apps describe mci web-ingress
IP=$(terraform -chdir=terraform output -raw global_ingress_ip)
curl -s http://$IP/            | jq     # app-a, shows which cluster/pod served it
curl -s http://$IP/app-b/      | jq     # app-b
curl -s http://$IP/api/checkout | jq    # app-a -> app-b (one trace across both)
```

**Evidence:** the `curl` output, `kubectl get pods,svc,hpa -n web-apps` from both contexts, and
the load balancer under *Network services → Load balancing*.

---

## Day 3 – Traffic, logs and BigQuery

```bash
./scripts/03-start-loadgen.sh       # continuous synthetic traffic (incl. some errors and slow calls)
```

Wait about 10 minutes, then confirm the sink tables exist:

```bash
bq ls app_logs ; bq ls cluster_logs ; bq ls lb_logs
./scripts/06-run-bq-queries.sh      # runs every sample query, saves CSVs to docs/evidence/bigquery/
```

Also open these in the console and take screenshots:

* *Logging → Logs Explorer*: `resource.type="k8s_container" resource.labels.namespace_name="web-apps"`
* *Trace → Trace explorer*: open a `/api/checkout` trace (spans from app-a and app-b)
* *Error Reporting*: the `ValueError` and `RuntimeError` groups
* *Monitoring → Uptime checks*: `web-global-ingress`

---

## Day 4 – Grafana dashboard

Pick **one** option.

### Option A – Grafana Cloud (free tier, "cloud-hosted Grafana" as in the brief)

1. Sign up at grafana.com → create a free stack.
2. Create a key for the read-only service account (keep it out of git):
   ```bash
   gcloud iam service-accounts keys create ~/grafana-reader.json \
     --iam-account "grafana-reader@$(gcloud config get-value project).iam.gserviceaccount.com"
   ```
3. Follow [`observability/grafana/datasources-grafana-cloud.md`](../observability/grafana/datasources-grafana-cloud.md)
   to add the **BigQuery** and **Google Cloud Monitoring** datasources.
4. Dashboards → New → Import → upload `observability/grafana/dashboard.json`.
   Select the datasources at the top and type your project ID in **GCP project**.

### Option B – Grafana inside gke-primary (no keys)

```bash
helm repo add grafana https://grafana.github.io/helm-charts && helm repo update
kubectl create ns monitoring
sed "s/__PROJECT_ID__/$(gcloud config get-value project)/g" observability/grafana/helm-values.yaml > /tmp/grafana.yaml
helm upgrade --install grafana grafana/grafana -n monitoring -f /tmp/grafana.yaml
kubectl -n monitoring get secret grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl -n monitoring port-forward svc/grafana 8080:80
```

Cloud Shell → **Web Preview → Preview on port 8080**, log in as `admin`, then import the dashboard.

**Evidence:** screenshot the full dashboard **and** export it (Share → Export → Save to file) into
`docs/evidence/`. The panels map to the brief:

| Brief requirement | Panel |
|---|---|
| BigQuery app error rates over time | 1. Application error rate over time (BigQuery) |
| Pod restart counts by namespace | 2. Pod restart counts by namespace |
| Request latency p50/p95/p99 | 3. Request latency percentiles |
| Resource utilization (CPU/Memory) | 4a CPU, 4b Memory |

Tip: to make the restart panel interesting, break something on purpose (see the troubleshooting
example) or run `kubectl -n web-apps delete pod -l app=app-b` a few times.

---

## Day 5 – Resilience tests

```bash
kubectl --context <primary-ctx> -n web-apps get hpa -w    # in a second Cloud Shell tab
./scripts/04-hpa-load-test.sh                             # HPA scales app-a out
./scripts/05-failover-test.sh                             # primary app-a -> 0, traffic moves to us-east1
```

Re-run `03_traffic_split_by_cluster.sql`: you will see gke-primary drop and gke-secondary take
everything, then recover. Screenshot the "Traffic split across clusters" panel.

---

## Day 6 – Document and publish

1. Fill in [`troubleshooting.md`](troubleshooting.md) with the issue **you** actually hit.
2. Put screenshots in `docs/evidence/` (see the checklist there).
3. Commit and push:
   ```bash
   git add . && git commit -m "Evidence, troubleshooting write-up" && git push
   ```

## Day 7 – Tear down

```bash
./scripts/99-teardown.sh
```

Then check *Billing → Reports* the next day to confirm costs stopped.
