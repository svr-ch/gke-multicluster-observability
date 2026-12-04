# Step-by-step setup guide

Everything runs in **Google Cloud Shell** (console → `>_`). These steps are the ones that worked
end to end. The problems hit along the way are explained in [troubleshooting.md](troubleshooting.md).

Rough cost: two small zonal clusters for a week ≈ $40–70 of free-trial credit. **Run
`scripts/99-teardown.sh` when you are done.**

> Cloud Shell ends idle sessions after about an hour. After any reconnect run the
> [session preamble](#session-preamble-run-after-every-reconnect) again. Every script is safe to re-run.

---

## 0. One-time Cloud Shell preparation

```bash
# Terraform (not preinstalled in every Cloud Shell image) - installed to ~/bin so it survives restarts
mkdir -p ~/bin && cd ~/bin
curl -fsSLo terraform.zip https://releases.hashicorp.com/terraform/1.9.8/terraform_1.9.8_linux_amd64.zip
unzip -o terraform.zip terraform && rm terraform.zip
grep -q 'HOME/bin' ~/.bashrc || echo 'export PATH="$HOME/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc && terraform version

# git identity (without it "git commit" fails and nothing is pushed)
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

GitHub pushes need a personal access token with the **repo** and **workflow** scopes, because the repo
contains a GitHub Actions workflow.

## 1. Get the code

```bash
git clone https://github.com/svr-ch/gke-multicluster-observability.git
cd gke-multicluster-observability
chmod +x scripts/*.sh
```

## 2. Credentials and the quota project

```bash
gcloud auth application-default login
# Terraform's API calls are billed/quota'd to the ADC quota project. Use your existing
# Cloud Shell project, and enable the APIs Terraform calls on it:
QP=$(gcloud config get-value project)
gcloud auth application-default set-quota-project "$QP"
gcloud services enable cloudbilling.googleapis.com serviceusage.googleapis.com \
  cloudresourcemanager.googleapis.com iam.googleapis.com compute.googleapis.com \
  container.googleapis.com gkehub.googleapis.com multiclusteringress.googleapis.com \
  multiclusterservicediscovery.googleapis.com bigquery.googleapis.com logging.googleapis.com \
  monitoring.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com \
  pubsub.googleapis.com dns.googleapis.com servicenetworking.googleapis.com \
  cloudbuild.googleapis.com --project "$QP"
gcloud billing accounts list          # copy ACCOUNT_ID (OPEN = True)
```

## 3. Infrastructure (Terraform, about 25 minutes)

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
nano terraform.tfvars     # project_id (globally unique), billing_account, sre_members, alert_email
terraform init && terraform validate
terraform plan -out tfplan            # about 100 resources
terraform apply tfplan
terraform output
gcloud config set project "$(terraform output -raw project_id)"
cd ..
```

If an apply stops with `SERVICE_DISABLED`, "identity pool" or "does not exist", wait a minute and
run `terraform apply` again (without the plan file). Some services finish provisioning after their
API is enabled.

**Evidence:** *Kubernetes Engine → Clusters*, and *Monitoring → VM instances* (private IPs only).

## 4. Build and deploy the applications

```bash
./scripts/01-build-and-push.sh          # Cloud Build by default (USE_CLOUD_BUILD=0 for local Docker)
gcloud container fleet ingress describe # check memberships are "OK" before using MCI
```

**Multi-cluster Ingress** (when the fleet ingress memberships are `OK` and the MCI CRDs exist in the config cluster):
```bash
kubectl --context gke_<project>_us-central1-b_gke-primary get crd | grep multiclusteringress
./scripts/02-deploy-apps.sh
```

**Single-cluster fallback** (what this project uses; see [troubleshooting #1](troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection)):
```bash
SINGLE_CLUSTER=1 ./scripts/02-deploy-apps.sh
```

Wait 5–10 minutes for the load balancer, then:
```bash
IP=$(terraform -chdir=terraform output -raw global_ingress_ip)
watch -n 15 "curl -s -o /dev/null -w '%{http_code}\n' http://$IP/"   # 000 -> 404/502 -> 200
curl -s http://$IP/ | jq
curl -s http://$IP/app-b/ | jq
curl -s http://$IP/api/checkout | jq       # app-a -> app-b -> Pub/Sub, one distributed trace
```

**Evidence:** browser on `http://<IP>/`, and *Network services → Load balancing*.

## 5. Traffic, logs and BigQuery

```bash
./scripts/03-start-loadgen.sh               # continuous synthetic traffic (incl. errors and slow calls)
# about 10 minutes later
bq ls app_logs ; bq ls cluster_logs ; bq ls lb_logs
./scripts/06-run-bq-queries.sh 2>&1 | tee ~/bq-results.txt   # CSVs -> docs/evidence/bigquery/
```

Check the sinks are not rejecting rows (should be 0):
```bash
bq query --use_legacy_sql=false 'SELECT COUNT(*) FROM `<project>.cluster_logs.export_errors` WHERE timestamp > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 HOUR)'
```

**Evidence:** a query with results in the BigQuery console; *Trace explorer* (open a `/api/checkout`
trace); *Error Reporting*.

## 6. Grafana (Grafana Cloud free tier)

1. Create a key for the read-only service account (never commit it):
   ```bash
   gcloud iam service-accounts keys create ~/grafana-reader.json \
     --iam-account grafana-reader@<project>.iam.gserviceaccount.com
   cloudshell download ~/grafana-reader.json
   cloudshell download observability/grafana/dashboard.json
   ```
2. Sign **up** at grafana.com (not "Sign in"), create a stack in a US region and launch it.
3. *Connections → Add new connection → Google BigQuery → Install* (retry if the first install fails).
4. *Connections → Data sources → Add new data source → Set up manually → Google BigQuery*:
   Authentication **Google JWT File**, upload `grafana-reader.json`, processing location **US**, then **Save & test**.
5. Same for **Google Cloud Monitoring**.
6. *Dashboards → New → Import →* upload `dashboard.json`. Check the data source drop-downs and the
   *GCP project* box at the top, then set the time range to *Last 3 hours*.

Alternative without an account: `observability/grafana/helm-values.yaml` (Grafana in-cluster with
Workload Identity).

## 7. Resilience tests

```bash
P=gke_<project>_us-central1-b_gke-primary
S=gke_<project>_us-east1-b_gke-secondary

# Self-healing: restart one app-b container per cluster (kill is a shell builtin)
for ctx in $P $S; do kubectl --context $ctx -n web-apps exec deploy/app-b -- sh -c 'kill -TERM 1'; done
kubectl --context $P -n web-apps get pods          # RESTARTS 1

# HPA: second tab
kubectl --context $P -n web-apps get hpa app-a -w
# first tab (in-cluster load, 20 clients, 4 minutes)
./scripts/04-hpa-load-test.sh
```

`scripts/05-failover-test.sh` only applies when Multi-cluster Ingress is in use.

## 8. Teardown

```bash
./scripts/99-teardown.sh
gcloud iam service-accounts keys list --iam-account grafana-reader@<project>.iam.gserviceaccount.com
```
The project is deleted by `terraform destroy` (`deletion_policy = "DELETE"`), which removes the key too.
Check *Billing → Reports* the next day.

---

## Session preamble (run after every reconnect)

```bash
cd ~/gke-multicluster-observability && source ~/.bashrc
gcloud config set project <project>
gcloud container clusters get-credentials gke-primary   --location us-central1-b
gcloud container clusters get-credentials gke-secondary --location us-east1-b
P=gke_<project>_us-central1-b_gke-primary
S=gke_<project>_us-east1-b_gke-secondary
```

Only paste commands into the terminal. Never paste command **output** back into it: lines such as
`=> [internal] ...` are executed by the shell and create stray files.
