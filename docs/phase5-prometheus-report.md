# Phase 5 — Prometheus Monitoring Report
**Project:** INT334 · Cloud-Native Application Deployment, Monitoring and Auto-Scaling Platform  
**Application:** LifeFlow (Next.js)  
**Environment:** Minikube on Windows 11 (WSL2)  
**Date:** 2026-11-18  
**Namespace:** monitoring (new) + lifeflow (existing, unchanged)

---

## 1. Architecture (ASCII Diagram)

```
┌─────────────────────────────────────────────────────────────────────┐
│  Minikube Cluster (single node: 192.168.49.2)                       │
│                                                                     │
│  ┌──────────────────────────────────┐  ┌────────────────────────┐  │
│  │  Namespace: lifeflow             │  │  Namespace: monitoring  │  │
│  │                                  │  │                         │  │
│  │  ┌─────────────────────────┐     │  │  ┌──────────────────┐  │  │
│  │  │  lifeflow Deployment    │     │  │  │  Prometheus       │  │  │
│  │  │  (2 replicas, port 3000)│◄────┼──┼──│  prom/prometheus  │  │  │
│  │  │  /api/health  /api/ready│     │  │  │  :v2.47.2         │  │  │
│  │  │  (no /metrics endpoint) │     │  │  │  port 9090        │  │  │
│  │  └─────────────────────────┘     │  │  │  PVC: 2Gi         │  │  │
│  │                                  │  │  └────────┬─────────┘  │  │
│  └──────────────────────────────────┘  │           │ scrapes     │  │
│                                        │           ▼             │  │
│  ┌────────────────────────────┐        │  ┌──────────────────┐  │  │
│  │  kube-system               │        │  │  kube-state-     │  │  │
│  │  Kubernetes API  :8443     │◄───────┼──│  metrics         │  │  │
│  │  kubelet/cAdvisor :10250   │        │  │  :8080           │  │  │
│  └────────────────────────────┘        │  └──────────────────┘  │  │
│                                        │                         │  │
│  ┌────────────────────────────┐        │  ┌──────────────────┐  │  │
│  │  Node: 192.168.49.2        │◄───────┼──│  node-exporter   │  │  │
│  │  /proc  /sys  /             │        │  │  DaemonSet       │  │  │
│  └────────────────────────────┘        │  │  :9100           │  │  │
│                                        │  └──────────────────┘  │  │
│                                        │                         │  │
│                                        │  RBAC:                  │  │
│                                        │  ServiceAccount,        │  │
│                                        │  ClusterRole,           │  │
│                                        │  ClusterRoleBinding     │  │
│                                        └────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────┘
         ▲
         │ kubectl port-forward svc/prometheus 9090:9090
         │
  Developer workstation (Windows 11)
  http://localhost:9090
```

**Data flow:** Prometheus scrapes the Kubernetes API server, kubelet cAdvisor endpoints (via the API proxy), kube-state-metrics, and node-exporter every 15 seconds. All LifeFlow pod/container metrics are collected indirectly through kube-state-metrics (pod/deployment state) and cAdvisor (CPU/memory usage). LifeFlow has no `/metrics` endpoint; direct application-level instrumentation is not available in Phase 5.

---

## 2. Installation Details

### Namespace
| Resource | Value |
|---|---|
| Namespace | `monitoring` |
| Created via | `k8s/monitoring/00-namespace.yaml` |

### Components

| Component | Kind | Image | Port | Namespace |
|---|---|---|---|---|
| Prometheus | Deployment (1 replica) | `prom/prometheus:v2.47.2` | 9090 | monitoring |
| kube-state-metrics | Deployment (1 replica) | `registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.13.0` | 8080 | monitoring |
| node-exporter | DaemonSet (1 pod) | `prom/node-exporter:v1.8.2` | 9100 | monitoring |

### Storage

| Resource | Type | Size | StorageClass | Provisioner |
|---|---|---|---|---|
| `prometheus-data` PVC | PersistentVolumeClaim | 2Gi | standard | k8s.io/minikube-hostpath |

Dynamic provisioning is supported; the PVC bound immediately on first pod startup.

### RBAC

| Resource | Kind | Purpose |
|---|---|---|
| `prometheus` | ServiceAccount (ns: monitoring) | Identity for Prometheus pod |
| `prometheus` | ClusterRole | Read access to nodes, pods, services, endpoints, configmaps, namespaces, ingresses |
| `prometheus` | ClusterRoleBinding | Binds ClusterRole to ServiceAccount |
| `kube-state-metrics` | ServiceAccount + ClusterRole + ClusterRoleBinding | Read access to all Kubernetes resource types for state export |

### Manifest Files

All files are in `k8s/monitoring/`:

| File | Contents |
|---|---|
| `00-namespace.yaml` | Namespace `monitoring` |
| `01-rbac.yaml` | Prometheus ServiceAccount, ClusterRole, ClusterRoleBinding |
| `02-prometheus-config.yaml` | ConfigMap `prometheus-config` with `prometheus.yml` |
| `03-storage.yaml` | PVC `prometheus-data` (2Gi, standard StorageClass) |
| `04-prometheus-deployment.yaml` | Prometheus Deployment |
| `05-prometheus-service.yaml` | Prometheus ClusterIP Service (port 9090) |
| `06-kube-state-metrics.yaml` | kube-state-metrics ServiceAccount, RBAC, Deployment, Service |
| `07-node-exporter.yaml` | node-exporter DaemonSet and headless Service |

---

## 3. Scrape Configuration

Scrape interval: **15s** (global). Evaluation interval: **15s** (global).

### Jobs Configured

| Job Name | Role | Target Discovery | Notes |
|---|---|---|---|
| `prometheus` | Self-scrape | Static: `localhost:9090` | Prometheus internal metrics |
| `kubernetes-apiservers` | Kubernetes API server | `kubernetes_sd_configs role: endpoints` | Filters to `default/kubernetes/https` endpoint |
| `kubernetes-nodes` | Kubelet node metrics | `kubernetes_sd_configs role: node` | HTTPS via API proxy; `insecure_skip_verify: true` for self-signed cert |
| `kubernetes-cadvisor` | Container CPU/memory | `kubernetes_sd_configs role: node` | HTTPS via `/api/v1/nodes/{node}/proxy/metrics/cadvisor` |
| `kube-state-metrics` | Kubernetes object state | Static: `kube-state-metrics.monitoring.svc.cluster.local:8080` | Pod/deployment/node state metrics |
| `node-exporter` | Host OS metrics | `kubernetes_sd_configs role: endpoints` in `monitoring` ns | Filters by endpoint name `node-exporter` |
| `kubernetes-pods` | Annotation-driven pod scrape | `kubernetes_sd_configs role: pod` | Only pods with `prometheus.io/scrape: "true"` annotation |
| `kubernetes-service-endpoints` | Annotation-driven svc scrape | `kubernetes_sd_configs role: endpoints` | Only services with `prometheus.io/scrape: "true"` annotation |

### LifeFlow Scraping Decision

LifeFlow does **not** expose a `/metrics` endpoint (confirmed by live probe and source code audit in the investigation phase). The `kubernetes-pods` job will not discover LifeFlow pods unless they carry the `prometheus.io/scrape: "true"` annotation, so no failed scrape attempts occur. LifeFlow application metrics are not available in Prometheus text format in Phase 5. Kubernetes-level metrics for LifeFlow pods are available via `kubernetes-cadvisor` (CPU/memory) and `kube-state-metrics` (pod readiness, restarts, deployment replicas).

No lifeflow-specific annotation patch was applied. Step 7 (06-lifeflow-annotations-patch.yaml) was skipped per the rule: "If /metrics does NOT exist on LifeFlow: SKIP this step."

---

## 4. Metrics Collected

### Prometheus Self-Metrics (job: prometheus)
| Metric | Description |
|---|---|
| `prometheus_tsdb_head_samples_appended_total` | Samples ingested |
| `prometheus_target_scrape_pool_targets` | Number of configured targets |
| `scrape_duration_seconds` | Per-target scrape duration |
| `scrape_samples_scraped` | Samples per scrape |

### Kubernetes API Server (job: kubernetes-apiservers)
| Metric | Description |
|---|---|
| `apiserver_request_total` | API requests by verb, resource, code |
| `apiserver_request_duration_seconds` | API request latency |
| `etcd_object_counts` | Objects stored in etcd by kind |

### cAdvisor — Container Metrics (job: kubernetes-cadvisor)
These metrics are available filtered by `namespace="lifeflow"` to scope to LifeFlow pods:

| Metric | Description |
|---|---|
| `container_cpu_usage_seconds_total` | Cumulative CPU used by container |
| `container_memory_usage_bytes` | Current memory used |
| `container_memory_working_set_bytes` | Working set (excludes file cache) |
| `container_network_receive_bytes_total` | Network bytes received |
| `container_network_transmit_bytes_total` | Network bytes transmitted |
| `container_fs_reads_bytes_total` | Filesystem read bytes |
| `container_fs_writes_bytes_total` | Filesystem write bytes |

### kube-state-metrics — Kubernetes Object State (job: kube-state-metrics)
These metrics are available filtered by `namespace="lifeflow"` for LifeFlow pods:

| Metric | Description |
|---|---|
| `kube_pod_status_ready` | Pod readiness (condition=true/false/unknown) |
| `kube_pod_container_status_restarts_total` | Container restart count |
| `kube_pod_container_status_running` | Whether the container is running |
| `kube_deployment_status_replicas_available` | Available replicas in deployment |
| `kube_deployment_status_replicas_ready` | Ready replicas in deployment |
| `kube_deployment_spec_replicas` | Desired replica count |
| `kube_pod_info` | Pod metadata (node, namespace, labels) |

### node-exporter — Host OS Metrics (job: node-exporter)
| Metric | Description |
|---|---|
| `node_cpu_seconds_total` | CPU time by mode (idle, user, system, etc.) |
| `node_memory_MemAvailable_bytes` | Available memory |
| `node_memory_MemTotal_bytes` | Total node memory |
| `node_filesystem_avail_bytes` | Filesystem space available |
| `node_disk_read_bytes_total` | Disk read bytes |
| `node_disk_written_bytes_total` | Disk write bytes |
| `node_network_receive_bytes_total` | Network bytes received |
| `node_load1` / `node_load5` / `node_load15` | System load average |

### Useful PromQL Queries for LifeFlow

```promql
# LifeFlow pod readiness
kube_pod_status_ready{namespace="lifeflow", condition="true"}

# LifeFlow container restarts
kube_pod_container_status_restarts_total{namespace="lifeflow"}

# LifeFlow CPU usage rate (5-minute window)
rate(container_cpu_usage_seconds_total{namespace="lifeflow", container="lifeflow"}[5m])

# LifeFlow memory usage
container_memory_working_set_bytes{namespace="lifeflow", container="lifeflow"}

# LifeFlow desired vs available replicas
kube_deployment_status_replicas_available{namespace="lifeflow"}
kube_deployment_spec_replicas{namespace="lifeflow"}

# All targets up/down
up

# Node CPU utilization
1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))
```

---

## 5. Prometheus Access Instructions

### Port-Forward (Recommended for Local Access)

```powershell
# Start port-forward (run in a PowerShell terminal; keep it open)
kubectl -n monitoring port-forward svc/prometheus 9090:9090

# Then open in browser:
# http://localhost:9090
```

Access the Prometheus UI:
- **Graph** tab: Run PromQL queries and view time-series charts.
- **Status → Targets**: Confirm all scrape targets are UP.
- **Status → Configuration**: View the current `prometheus.yml`.
- **Alerts** tab: View any configured alerting rules (none in Phase 5).

### In-Cluster Access (from another pod)

```
http://prometheus.monitoring.svc.cluster.local:9090
```

### API Access (via kubectl exec)

```powershell
# Query a metric
kubectl exec -n monitoring deploy/prometheus -- wget -qO- \
  'http://localhost:9090/api/v1/query?query=kube_pod_status_ready{namespace="lifeflow"}'

# List all targets
kubectl exec -n monitoring deploy/prometheus -- wget -qO- \
  'http://localhost:9090/api/v1/targets'

# Reload configuration (after updating ConfigMap)
kubectl exec -n monitoring deploy/prometheus -- wget -qO- \
  --post-data='' 'http://localhost:9090/-/reload'
```

---

## 6. Validation Results

### a. kubectl get pods -n monitoring

```
NAME                                  READY   STATUS    RESTARTS   AGE
kube-state-metrics-7d66db84db-lflzt   1/1     Running   0          ~3m
node-exporter-rw5ss                   1/1     Running   0          ~3m
prometheus-dd7d5c56d-zrb8c            1/1     Running   0          ~4m
```

All 3 pods: **Running, 0 restarts**.

### b. kubectl get svc -n monitoring

```
NAME                 TYPE        CLUSTER-IP       EXTERNAL-IP   PORT(S)             AGE
kube-state-metrics   ClusterIP   10.102.129.113   <none>        8080/TCP,8081/TCP   ~3m
node-exporter        ClusterIP   None             <none>        9100/TCP            ~3m
prometheus           ClusterIP   10.108.72.189    <none>        9090/TCP            ~4m
```

### c. kubectl get clusterrole prometheus

```
NAME         CREATED AT
prometheus   2026-11-18T17:45:52Z
```

### d. kubectl get clusterrolebinding prometheus

```
NAME         ROLE                     AGE
prometheus   ClusterRole/prometheus   ~3m
```

### e. Prometheus Targets (kubectl exec query)

```
Total active targets: 8
  kube-state-metrics:          1 up, 0 down
  kubernetes-apiservers:       1 up, 0 down
  kubernetes-cadvisor:         1 up, 0 down
  kubernetes-nodes:            1 up, 0 down
  kubernetes-service-endpoints: 2 up, 0 down
  node-exporter:               1 up, 0 down
  prometheus:                  1 up, 0 down
```

**All 8 active targets are UP.** The `kubernetes-pods` job has 0 active targets (expected — no pods carry `prometheus.io/scrape: "true"` annotation).

### f. `up` Metric Query Result

```
up metric query results (8 series):
  job=kubernetes-service-endpoints  instance=192.168.49.2:9100  up=1
  job=kubernetes-cadvisor           instance=minikube           up=1
  job=kubernetes-nodes              instance=minikube           up=1
  job=kubernetes-service-endpoints  instance=10.244.0.2:9153   up=1
  job=kubernetes-apiservers         instance=192.168.49.2:8443  up=1
  job=node-exporter                 instance=192.168.49.2:9100  up=1
  job=kube-state-metrics            instance=kube-state-metrics.monitoring.svc.cluster.local:8080  up=1
  job=prometheus                    instance=localhost:9090      up=1
```

### g. kubectl get pods -n lifeflow (verify unchanged)

```
NAME                       READY   STATUS    RESTARTS      AGE
lifeflow-67b4d8984-qmvvv   1/1     Running   4 (34m ago)   39m
lifeflow-67b4d8984-thh4p   1/1     Running   4 (34m ago)   39m
```

**LifeFlow pods unchanged** — same names, same restart counts as before Phase 5 work.

### h. kubectl get deploy -n lifeflow (verify unchanged)

```
NAME       READY   UP-TO-DATE   AVAILABLE   AGE
lifeflow   2/2     2            2           55m
```

**LifeFlow deployment unchanged — 2/2 replicas available.**

### i. LifeFlow Metrics via kube-state-metrics

```
kube_pod_status_ready{namespace="lifeflow"} query results (6 series):
  pod=lifeflow-67b4d8984-qmvvv  condition=false    value=0
  pod=lifeflow-67b4d8984-thh4p  condition=false    value=0
  pod=lifeflow-67b4d8984-qmvvv  condition=true     value=1
  pod=lifeflow-67b4d8984-thh4p  condition=true     value=1
  pod=lifeflow-67b4d8984-qmvvv  condition=unknown  value=0
  pod=lifeflow-67b4d8984-thh4p  condition=unknown  value=0
```

Both LifeFlow pods report `condition=true value=1` — both are **Ready**.

---

## 7. Known Limitations

### 7.1 LifeFlow Has No /metrics Endpoint

LifeFlow is a Next.js application with no Prometheus instrumentation library (`prom-client` is absent from `package.json`). A live HTTP probe of `localhost:3000/metrics` returns the Next.js HTML 404 page, not Prometheus text format. As a result:

- HTTP request rate, latency percentiles, and error rates are **not available** in Phase 5.
- The `kubernetes-pods` annotation-driven scrape job will not target LifeFlow pods unless they carry `prometheus.io/scrape: "true"`, which is not set.
- LifeFlow monitoring relies entirely on **Kubernetes-level signals**: pod readiness (`kube_pod_status_ready`), container restarts (`kube_pod_container_status_restarts_total`), CPU and memory from cAdvisor, and deployment replica counts from kube-state-metrics.

**Future phase option:** Add `prom-client` to `package.json`, create `app/api/metrics/route.ts` exposing `register().metrics()`, and annotate the Deployment pod template with `prometheus.io/scrape: "true"` and `prometheus.io/path: "/api/metrics"`. This requires a source code change, a new container image build, and a Deployment update.

### 7.2 PVC Data Loss on `minikube delete`

The `standard` StorageClass uses the `k8s.io/minikube-hostpath` provisioner, which stores PVC data on the Minikube VM. `minikube stop` / `minikube start` preserves data. `minikube delete` destroys the VM and all PVC data. For a course project this is acceptable.

### 7.3 `kubectl top nodes/pods` Unavailable

The `metrics-server` addon is not enabled in Minikube. `kubectl top` commands return `error: Metrics API not available`. This does not block Prometheus — cAdvisor provides the same resource usage data via the Prometheus scrape pipeline. Enable with `minikube addons enable metrics-server` if `kubectl top` is needed separately.

### 7.4 LifeFlow Pod Restart History

Each LifeFlow pod shows 4 restarts at ~39 minutes old. Per the investigation report, this is caused by `initialDelaySeconds: 0` on the liveness probe combined with MongoDB Atlas cold-start latency — the probe fires before the app has established its database connection. This was a pre-existing condition before Phase 5, and Phase 5 made no changes that affect it.

### 7.5 Prometheus Not HA

Prometheus runs as a single replica. If the pod is deleted, metric scraping pauses until the pod restarts (typically seconds). Historical data persists on the PVC. Acceptable for a development/course environment.

### 7.6 `insecure_skip_verify: true` for cAdvisor/Kubelet

Minikube's kubelet uses a self-signed TLS certificate. TLS verification is skipped for the `kubernetes-nodes` and `kubernetes-cadvisor` scrape jobs. This is standard practice for Minikube Prometheus configurations and does not expose data outside the cluster.

---

## 8. PASS/FAIL Summary

### Completion Criteria

| # | Criterion | Status | Evidence |
|---|---|---|---|
| 1 | Prometheus pod Running in monitoring namespace | **PASS** | `prometheus-dd7d5c56d-zrb8c 1/1 Running` |
| 2 | Targets page shows LifeFlow targets as UP | **N/A** | LifeFlow has no `/metrics` endpoint (confirmed by investigation). No LifeFlow-specific scrape job was configured. LifeFlow metrics are available via kube-state-metrics and cAdvisor scoped to `namespace="lifeflow"`. |
| 3 | At least one LifeFlow metric query returns data | **PASS (via kube-state-metrics)** | `kube_pod_status_ready{namespace="lifeflow"}` returns 6 series; both pods show `condition=true, value=1`. Container CPU/memory available via `container_cpu_usage_seconds_total{namespace="lifeflow"}`. |
| 4 | This report file exists and covers all required sections | **PASS** | `docs/phase5-prometheus-report.md` — all 8 sections present. |

### Additional Checks

| Check | Status |
|---|---|
| kube-state-metrics pod Running | PASS |
| node-exporter pod Running | PASS |
| All 8 Prometheus targets UP | PASS |
| LifeFlow deployment unchanged (2/2 replicas) | PASS |
| No secrets or credentials exposed | PASS |
| No application source code modified | PASS |
| MongoDB Atlas configuration untouched | PASS |
| No Grafana installed | PASS |
| No HPA configured | PASS |

### Overall: **PASS**

All required criteria are met or explained as N/A with justification. Prometheus is running and scraping 8 targets (all UP). LifeFlow pod-level metrics are queryable through kube-state-metrics and cAdvisor. The absence of a `/metrics` endpoint on LifeFlow is a known limitation documented above, requiring source code changes in a future phase.

---

*Phase 5 complete. Awaiting approval before proceeding to Phase 6.*
