# Assessment evidence

Drop screenshots and exports here (PNG/JSON/CSV) and tick them off.

| Assessment item | File(s) to add | Done |
|---|---|---|
| Working cluster with accessible endpoint | `01-clusters.png`, `02-curl-output.txt` (output of `curl http://<IP>/` and `/app-b/`), `03-load-balancer.png` | ☐ |
| Grafana dashboard | `04-grafana-dashboard.png`, `grafana-dashboard-export.json` | ☐ |
| BigQuery log analysis | `bigquery/*.csv` (from `scripts/06-run-bq-queries.sh`), `05-bigquery-console.png` | ☐ |
| Troubleshooting scenario | written in `../troubleshooting.md`, screenshots `06-issue-before.png`, `07-issue-after.png` | ☐ |
| Extras | `08-cloud-trace.png`, `09-error-reporting.png`, `10-failover-traffic-split.png`, `11-hpa-scaling.png` | ☐ |

Do **not** commit `grafana-reader.json` or any other key file.
