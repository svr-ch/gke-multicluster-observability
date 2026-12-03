# Grafana Cloud datasource settings (Option A)

Both datasources authenticate with a JSON key for the `grafana-reader` service account
(created by Terraform with `bigquery.dataViewer`, `bigquery.jobUser`, `monitoring.viewer`).

```bash
gcloud iam service-accounts keys create grafana-reader.json \
  --iam-account "grafana-reader@${PROJECT_ID}.iam.gserviceaccount.com"
# Never commit this file (it is in .gitignore). Delete the key when the assessment is over.
```

| Datasource | Plugin | Settings |
|---|---|---|
| BigQuery | `grafana-bigquery-datasource` (install from Administration → Plugins) | Authentication: Google JWT File → upload `grafana-reader.json`; Default project: your project; Processing location: `US` |
| Google Cloud Monitoring | built in (`stackdriver`) | Authentication: Google JWT File → same key; Default project: your project |

Then **Dashboards → New → Import → Upload `dashboard.json`**, choose the two datasources in the
variable drop-downs at the top, and type your project ID into the **GCP project** box.
