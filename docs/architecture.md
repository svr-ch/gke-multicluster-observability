# Architecture

> **As deployed:** the diagram shows the target design with Multi-cluster Ingress. In this project the
> global IP is served by a single-cluster GKE Ingress on `gke-primary` (same LB type, Cloud Armor and NEGs),
> because the fleet ingress controller never connected. See [troubleshooting #1](troubleshooting.md#1-multi-cluster-ingress-stuck-at-lost-connection).

## High-level diagram

```mermaid
flowchart TB
    user([Customer browser]) -->|"1 DNS: www.yourapp.com -> global IP<br/>(or the raw IP if no domain)"| dns[Cloud DNS]
    user -->|"2 HTTP(S) to single anycast IP"| glb

    subgraph edge["Google edge (global)"]
        glb["Global external Application LB<br/>programmed by Multi-cluster Ingress<br/>SSL termination · URL map /, /app-b/*"]
        armor["Cloud Armor WAF<br/>SQLi / XSS / rate limit"]
        glb --- armor
    end

    subgraph proj["GCP project (Terraform) · VPC vpc-web-platform"]
        direction TB
        subgraph c1["gke-primary · us-central1 · gke-primary-subnet 10.10.0.0/20 (config cluster)"]
            neg1[("NEGs")] --> a1["app-a pods x3 (HPA 2-6)"]
            neg1 --> b1["app-b pods x2 (HPA 2-4)"]
            a1 -->|east-west ClusterIP| b1
        end
        subgraph c2["gke-secondary · us-east1 · gke-secondary-subnet 10.11.0.0/20"]
            neg2[("NEGs")] --> a2["app-a pods x3"]
            neg2 --> b2["app-b pods x2"]
            a2 --> b2
        end
        nat["Cloud Router + Cloud NAT<br/>(per region, private nodes egress)"]
        ilb["Internal LB app-b-internal<br/>(global access, VPC only)"]
        ar[("Artifact Registry<br/>web-apps")]
        sm[("Secret Manager<br/>app-a-api-key")]
        ps[("Pub/Sub topic: orders")]
    end

    glb -->|"3 proximity routing + health-check failover"| neg1
    glb --> neg2
    b1 --> ps
    b2 --> ps
    a1 -. Workload Identity .-> sm
    c1 --> nat
    c2 --> nat
    b2 --- ilb

    subgraph obs["Observability"]
        cl["Cloud Logging"] -->|"log sinks (partitioned tables)"| bq[("BigQuery<br/>app_logs · cluster_logs · lb_logs")]
        cm["Cloud Monitoring<br/>system + kube-state metrics, uptime check, alerts"]
        ct["Cloud Trace (OpenTelemetry)"]
        er["Error Reporting"]
        graf["Grafana<br/>BigQuery + Cloud Monitoring datasources"]
        bq --> graf
        cm --> graf
    end

    c1 -->|stdout JSON logs, events, control plane| cl
    c2 --> cl
    glb -->|request logs| cl
    c1 --> cm
    c2 --> cm
    a1 --> ct
    b1 --> ct
    cl --> er
```

## Network address plan

| Subnet | Region | Primary range | Pods (secondary) | Services (secondary) | Purpose |
|---|---|---|---|---|---|
| gke-primary-subnet | us-central1 | 10.10.0.0/20 | 10.20.0.0/16 | 10.30.0.0/20 | Cluster 1 nodes |
| gke-secondary-subnet | us-east1 | 10.11.0.0/20 | 10.21.0.0/16 | 10.31.0.0/20 | Cluster 2 nodes |
| lb-proxy-primary-subnet | us-central1 | 10.40.0.0/23 | – | – | Proxy-only (internal L7 LBs) |
| lb-proxy-secondary-subnet | us-east1 | 10.41.0.0/23 | – | – | Proxy-only (internal L7 LBs) |
| ops-monitoring-subnet | us-central1 | 10.50.0.0/24 | – | – | Ops / bastion / monitoring VMs |
| PSA range (peering) | global | /20 auto | – | – | Private Service Access (Cloud SQL, Memorystore) |
| Control planes | – | 172.16.0.0/28, 172.16.0.16/28 | – | – | Private cluster masters |

## Customer request walkthrough

| Step | What happens | Implemented by |
|---|---|---|
| 1. DNS | `www.<domain>` resolves to the reserved global IP | `google_dns_record_set.www` (only if `domain_name` is set) |
| 2. Global LB | Anycast IP terminates at the nearest Google edge; TLS ends there; Cloud Armor inspects | MCI-created URL map + `web-waf` policy via BackendConfig |
| 3. Routing | LB picks the closest healthy cluster's NEG; unhealthy cluster is skipped | MultiClusterService `app-a-mcs`, `app-b-mcs`; BackendConfig health checks |
| 4. Ingress | Container-native LB: traffic goes straight to pod IPs (no kube-proxy hop) | NEGs created by the MCI controller in each cluster |
| 5. Service → pods | Spread across replicas; rolling updates use `maxUnavailable: 0`, readiness probes and a `preStop` drain | Deployments, PDBs, HPAs |
| 6. Response | Pods → NEG → LB → customer. Access logs, LB logs, traces and metrics are emitted | JSON logs, LB logging (`sampleRate: 1.0`), OpenTelemetry |
