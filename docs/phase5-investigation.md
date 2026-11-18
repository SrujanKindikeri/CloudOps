# Phase 5 Investigation Report — Prometheus Monitoring
## INT334 · LifeFlow · Minikube on Windows 11 · Namespace: lifeflow

**Date:** 2026-11-18  
**Agent:** Investigation (read-only — no cluster or filesystem changes were made)

---

## 1. Cluster Inventory Findings

### 1.1 Namespaces and Workloads

```
NAMESPACE     WORKLOAD                           STATUS
kube-system   coredns (deploy, 1/1)              Running
kube-system   kindnet (daemonset)                Running
kube-system   kube-proxy (daemonset)             Running
kube-system   storage-provisioner (pod)          Running
lifeflow      lifeflow (deploy, 2/2 replicas)    Running — 4 restarts each (21 min old)
```

**No Prometheus, kube-state-metrics, node-exporter, or any monitoring component is installed in any namespace.**

### 1.2 Existing Manifests

All manifests live under `c:\Users\kindi\OneDrive\Documents\CloudOps\LifeFlow\k8s\`:

| File | Kind | Key Details |
|---|---|---|
| `namespace.yaml` | Namespace | name: lifeflow, label: app.kubernetes.io/name=lifeflow |
| `deployment.yaml` | Deployment | 2 replicas, image: docker.io/library/lifeflow:phase3, port: 3000/TCP |
| `service.yaml` | Service | ClusterIP 10.105.108.152, port 3000/TCP, targetPort: http |
| `configmap.yaml` | ConfigMap | name: lifeflow-config, 28 env vars (LOG_LEVEL: info, MONGODB_DB_NAME: test) |
| `secret.example.yaml` | Secret (example) | template only — no live secret values |

**App port confirmed: 3000** (containerPort named `http`, Service port 3000 → targetPort `http`).

The Deployment pod template carries **no** `prometheus.io/*` annotations.

### 1.3 Node

```
NAME       STATUS   ROLES           AGE      VERSION   INTERNAL-IP    OS
minikube   Ready    control-plane   6h31m    v1.37.0   192.168.49.2   Debian GNU/Linux 12 (bookworm) / WSL2
```

`kubectl top nodes` returned `error: Metrics API not available` — metrics-server addon is **not** enabled.

---

## 2. /metrics Endpoint — Does It Exist?

**NO — LifeFlow does not expose a `/metrics` endpoint.**

### 2.1 Live Probe Evidence

```
kubectl -n lifeflow exec deploy/lifeflow -- curl -s http://localhost:3000/metrics
```

**Result:** Next.js served its HTML 404 page (the full Next.js shell with `_next/static/chunks/...` script tags). There is no `Content-Type: text/plain; version=0.0.4` Prometheus exposition format response — the route simply does not exist. The app renders its standard not-found page because Next.js catches unmatched routes with the built-in 404 handler.

### 2.2 Source Code Verification

Searched all files under `LifeFlow/app/`, `LifeFlow/lib/`, `LifeFlow/hooks/`, `LifeFlow/components/` for:
- `prom-client`
- `opentelemetry`
- `collectDefaultMetrics`
- `/metrics`

**Zero matches.** The pattern search covered all `.ts` and `.tsx` files outside `node_modules/`.

### 2.3 Dependency Verification (`package.json`)

The `dependencies` and `devDependencies` in `LifeFlow/package.json` contain:

```
next, react, mongoose, iron-session, bcryptjs, zod, recharts, 
framer-motion, lucide-react, nodemailer, web-push, tesseract.js, ...
```

**No `prom-client`, `@opentelemetry/*`, `express-prometheus-middleware`, or any metrics library is present.**

### 2.4 Metrics Unavailable Without Source Change

Because `/metrics` does not exist, the following application-level metrics **cannot** be collected without modifying the source:

| Metric | What it would measure |
|---|---|
| `http_requests_total` | Request counts by route, method, status code |
| `http_request_duration_seconds` | P50/P95/P99 latency per route |
| `nodejs_eventloop_lag_seconds` | Node.js event loop saturation |
| `nodejs_active_handles_total` | File descriptors and open connections |
| `nodejs_heap_bytes` | V8 heap used/total |
| `process_cpu_seconds_total` | Per-process CPU |

**Decision: source code will NOT be modified in Phase 5.** See Section 7 for the instrumentation plan if the user approves it in a future phase.

---

## 3. Health Endpoint Evidence

### 3.1 /api/health (liveness + DB check)

```
GET http://localhost:3000/api/health
→ 200 OK
{"status":"ok","database":"connected","timestamp":"2026-11-18T17:35:45.312Z","version":"0.1.0","uptime":1329}
```

Returns 200 when MongoDB Atlas is reachable, 503 when not. Fields: `status`, `database`, `timestamp`, `version`, `uptime`.

### 3.2 /api/ready (lightweight readiness)

```
GET http://localhost:3000/api/ready
→ 200 OK
{"status":"ready","timestamp":"2026-11-18T17:35:47.407Z","checks":{"env":"ok"}}
```

Checks only env vars (`MONGODB_URI`, `SESSION_SECRET`) — no DB call. Returns 503 when vars are missing.

Both endpoints are suitable for Prometheus blackbox probing (HTTP status 2xx checks).

---

## 4. Storage Class Assessment

```
NAME                 PROVISIONER                RECLAIMPOLICY   VOLUMEBINDINGMODE   ALLOWVOLUMEEXPANSION
standard (default)   k8s.io/minikube-hostpath   Delete          Immediate           false
```

The `minikube-hostpath` provisioner supports **dynamic provisioning** — a PVC will bind immediately without pre-creating a PV. However:

- Minikube runs as a single-node cluster on WSL2.
- The hostpath provisioner stores data at a path on the Minikube VM, which persists across `minikube stop/start` **but is wiped on `minikube delete`**.
- `ALLOWVOLUMEEXPANSION: false` — once created, the PVC size cannot be resized online.

**Decision: use a 2Gi PVC with the standard storage class.** Rationale: Prometheus retains time-series data on disk, and an `emptyDir` would lose all metrics history every time the pod restarts (Prometheus pods restart during updates). For a course project on Minikube, a PVC gives acceptable durability (survives `minikube stop/start`) with no operational overhead. The risk of data loss on `minikube delete` is acceptable; the assignment does not require long-term retention.

---

## 5. What Can Be Scraped Without Source Changes

| Target | What Prometheus collects | Method |
|---|---|---|
| LifeFlow pods | Kubernetes pod/container CPU, memory, restarts | Via kube-state-metrics + cAdvisor |
| LifeFlow HTTP availability | Whether /api/health returns 2xx | Prometheus scraping health endpoint directly (not blackbox-exporter — simpler) |
| Kubernetes API objects | pod_status_ready, deployment_replicas, container_restarts | kube-state-metrics |
| Node metrics (CPU, memory, disk, network) | node_cpu_seconds_total, node_memory_MemAvailable_bytes, etc. | node-exporter DaemonSet |
| Prometheus itself | prometheus_tsdb_*, scrape_duration_seconds | Self-scrape |

**kube-state-metrics** is worth deploying — it needs ~50 MiB RAM and gives deployment/pod/container state metrics with no source changes.

**node-exporter** is worth deploying as a DaemonSet — it needs ~20 MiB RAM and gives host-level metrics (CPU, memory, disk, filesystem) which are valuable for understanding whether the Minikube VM is resource-constrained.

Minikube has cAdvisor built into the kubelet (port 10250, path `/metrics/cadvisor`). Prometheus can scrape it directly using the kubelet service discovery job.

---

## 6. Prometheus Installation Method Decision

**Decision: raw Kubernetes manifests (no Helm).**

Rationale:

| Factor | Raw Manifests | Helm (kube-prometheus-stack) |
|---|---|---|
| Alignment with project requirements | Manifests stored in `k8s/monitoring/` per the spec | Helm chart generates ~60 resources; hard to track in a manifest dir |
| Learning clarity | Each resource is explicit and readable | Generated templates are opaque |
| Minikube resource fit | Deploy only what is needed (~512 MiB total) | Full kube-prometheus-stack requires ~2 GiB RAM |
| No Grafana yet | Easy to omit | Chart deploys Grafana by default; disabling requires extra flags |
| Course assignment context | Demonstrably hand-authored | Helm install is one command with limited educational value |

The tradeoff is that raw manifests require manually specifying scrape configs; Helm would auto-configure them. For a 3-component stack (Prometheus + kube-state-metrics + node-exporter), the manual work is manageable.

---

## 7. RBAC Requirements

Prometheus needs read access to cluster-wide Kubernetes API resources to perform pod/endpoint service discovery and to scrape metrics from kubelets. This requires a ClusterRole (not a namespaced Role).

**Resources required:**

```
nodes, nodes/metrics, nodes/proxy, services, endpoints, pods, 
configmaps, ingresses, deployments, replicasets, daemonsets
```

**Verbs required:** `get`, `list`, `watch`

**Additional non-resource URL rules:** `/metrics`, `/metrics/cadvisor`

Three RBAC objects are needed:
1. `ServiceAccount` — `prometheus` in namespace `monitoring`
2. `ClusterRole` — `prometheus` with the above rules
3. `ClusterRoleBinding` — binds the ClusterRole to the ServiceAccount

---

## 8. Implementation Plan

### 8.1 Namespace

Create a dedicated `monitoring` namespace. This isolates Prometheus from the `lifeflow` application namespace and follows the requirement in the original spec.

### 8.2 File List to Create

All files go under `c:\Users\kindi\OneDrive\Documents\CloudOps\k8s\monitoring\`:

```
k8s/monitoring/
├── namespace.yaml                    # monitoring namespace
├── rbac.yaml                         # ServiceAccount + ClusterRole + ClusterRoleBinding
├── prometheus-configmap.yaml         # prometheus.yml scrape configuration
├── prometheus-pvc.yaml               # 2Gi PVC using standard storage class
├── prometheus-deployment.yaml        # Prometheus 2.x Deployment (1 replica)
├── prometheus-service.yaml           # ClusterIP Service port 9090
├── kube-state-metrics-deployment.yaml
├── kube-state-metrics-service.yaml
├── node-exporter-daemonset.yaml
└── node-exporter-service.yaml
```

No Ingress is needed — Prometheus is accessed via `kubectl port-forward` during this phase (no external exposure required, and no Ingress controller is installed in the cluster).

### 8.3 Prometheus scrape_config

The full `prometheus.yml` to embed in the ConfigMap:

```yaml
global:
  scrape_interval:     15s
  evaluation_interval: 15s

scrape_configs:

  # Prometheus self-scrape
  - job_name: 'prometheus'
    static_configs:
      - targets: ['localhost:9090']

  # Kubernetes API server
  - job_name: 'kubernetes-apiservers'
    kubernetes_sd_configs:
      - role: endpoints
    scheme: https
    tls_config:
      ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
    bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
    relabel_configs:
      - source_labels: [__meta_kubernetes_namespace, __meta_kubernetes_service_name, __meta_kubernetes_endpoint_port_name]
        action: keep
        regex: default;kubernetes;https

  # Kubelet cAdvisor — container CPU/memory metrics
  - job_name: 'kubernetes-cadvisor'
    kubernetes_sd_configs:
      - role: node
    scheme: https
    tls_config:
      ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
      insecure_skip_verify: true
    bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
    relabel_configs:
      - action: labelmap
        regex: __meta_kubernetes_node_label_(.+)
      - target_label: __address__
        replacement: kubernetes.default.svc:443
      - source_labels: [__meta_kubernetes_node_name]
        regex: (.+)
        target_label: __metrics_path__
        replacement: /api/v1/nodes/${1}/proxy/metrics/cadvisor

  # kube-state-metrics
  - job_name: 'kube-state-metrics'
    static_configs:
      - targets: ['kube-state-metrics.monitoring.svc.cluster.local:8080']

  # node-exporter
  - job_name: 'node-exporter'
    kubernetes_sd_configs:
      - role: endpoints
        namespaces:
          names: ['monitoring']
    relabel_configs:
      - source_labels: [__meta_kubernetes_endpoints_name]
        action: keep
        regex: node-exporter

  # LifeFlow pods — scrape /api/health as a probe metric (annotation-driven)
  # Note: returns JSON, not Prometheus format. This job records the HTTP status
  # via the up/scrape_duration_seconds meta-metrics only.
  # Full application metrics require prom-client instrumentation (Phase 5+).
  - job_name: 'lifeflow-health'
    kubernetes_sd_configs:
      - role: pod
        namespaces:
          names: ['lifeflow']
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scrape]
        action: keep
        regex: "true"
      - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_path]
        action: replace
        target_label: __metrics_path__
        regex: (.+)
      - source_labels: [__address__, __meta_kubernetes_pod_annotation_prometheus_io_port]
        action: replace
        regex: ([^:]+)(?::\d+)?;(\d+)
        replacement: $1:$2
        target_label: __address__
      - action: labelmap
        regex: __meta_kubernetes_pod_label_(.+)
      - source_labels: [__meta_kubernetes_namespace]
        action: replace
        target_label: kubernetes_namespace
      - source_labels: [__meta_kubernetes_pod_name]
        action: replace
        target_label: kubernetes_pod_name
```

**Note on the `lifeflow-health` job:** because LifeFlow has no `/metrics` endpoint, Prometheus will record the scrape as `up=0` (scrape failed — not Prometheus format) unless the LifeFlow Deployment is annotated with `prometheus.io/scrape: "true"` and `prometheus.io/path: "/api/health"`. Even then, `/api/health` returns JSON, not the Prometheus text exposition format, so Prometheus will record `up=0` for content-type mismatch. This gives useful signal: `up == 0` means the pod is not exposing metrics (expected), while `up == 1` would indicate a /metrics route was added. The `kube-state-metrics` and `cAdvisor` jobs are where actual LifeFlow pod metrics come from.

A cleaner alternative is to add the annotation to the Deployment patch and point it at a real `/metrics` endpoint — but that requires source changes. Without source changes, the most useful LifeFlow-specific signal is kube-state-metrics' `kube_pod_status_ready`, `kube_pod_container_status_restarts_total`, and cAdvisor's `container_cpu_usage_seconds_total` and `container_memory_usage_bytes`, all scoped to `namespace="lifeflow"`.

### 8.4 Deployment Annotation Patch (Passive — No Restart)

To allow Prometheus pod service discovery to find LifeFlow pods without triggering a rolling restart, add these annotations to the Deployment pod template:

```yaml
# To add to spec.template.metadata.annotations in deployment.yaml:
prometheus.io/scrape: "true"
prometheus.io/port:   "3000"
prometheus.io/path:   "/api/health"
```

This is a metadata-only change. `kubectl apply` on the Deployment will trigger a rolling restart (Kubernetes always restarts pods when the pod template changes, including annotation changes). The implementer must decide whether to accept this restart. Since both replicas are healthy and rolling restart with `maxUnavailable: 1` keeps the app available throughout, this is low risk.

**If the restart is unacceptable:** skip the annotation. kube-state-metrics and cAdvisor still provide per-pod metrics for LifeFlow pods without any annotation — they use label selectors, not pod annotations, for attribution.

### 8.5 Resource Budget

| Component | CPU request | Memory request | CPU limit | Memory limit |
|---|---|---|---|---|
| Prometheus | 200m | 256Mi | 500m | 512Mi |
| kube-state-metrics | 100m | 64Mi | 200m | 128Mi |
| node-exporter (DaemonSet) | 50m | 32Mi | 100m | 64Mi |
| **Total** | **350m** | **352Mi** | **800m** | **704Mi** |

The existing LifeFlow deployment uses 2 × 250m CPU request and 2 × 256Mi memory request. Total cluster requests after Phase 5: ~850m CPU and ~864Mi RAM. The Minikube node has sufficient headroom for this — Kubernetes control plane components themselves consume roughly 200m CPU and 400Mi RAM on this single node.

### 8.6 Prometheus Access Instructions

After deployment:

```
kubectl -n monitoring port-forward svc/prometheus 9090:9090
```

Then open `http://localhost:9090` in a browser. No username/password is configured (not required for a local course project).

Useful queries to validate the deployment:

```promql
# Confirm all scrape targets are up
up

# LifeFlow pod readiness (from kube-state-metrics)
kube_pod_status_ready{namespace="lifeflow"}

# LifeFlow pod restarts
kube_pod_container_status_restarts_total{namespace="lifeflow"}

# LifeFlow container CPU (from cAdvisor)
rate(container_cpu_usage_seconds_total{namespace="lifeflow"}[5m])

# LifeFlow container memory
container_memory_usage_bytes{namespace="lifeflow"}

# Node CPU usage
rate(node_cpu_seconds_total{mode!="idle"}[5m])
```

---

## 9. Source Code Modification Decision

**Phase 5 will NOT modify LifeFlow source code.**

If application-level HTTP metrics (request rate, latency, error rate) are needed in a future phase, the required changes would be:

1. Add `prom-client` to `package.json` dependencies.
2. Create `app/api/metrics/route.ts` — a Next.js Route Handler that calls `register().metrics()` and returns the response with `Content-Type: text/plain; version=0.0.4`.
3. Add `collectDefaultMetrics()` call in a shared server-side startup module (`lib/startup.ts`).
4. Optionally add a custom `http_requests_total` counter by wrapping route handlers or using Next.js middleware.
5. Update the Prometheus scrape config to point `prometheus.io/path` at `/api/metrics`.

This is a 3–5 file change that requires a new container image build and re-deploy. It has no impact on existing functionality and is the standard approach for Next.js apps. It should be proposed as a Phase 5 follow-on or Phase 6 task.

---

## 10. Blockers and Risks

| Item | Severity | Detail |
|---|---|---|
| metrics-server not installed | Low | `kubectl top nodes/pods` will not work. Does not block Prometheus — cAdvisor provides the same data. Enable with `minikube addons enable metrics-server` if `kubectl top` is desired. |
| LifeFlow pod restarts (4 each) | Low | Pods have restarted 4 times in 26 minutes. Likely a startup timing issue (MongoDB Atlas connection delay hitting the liveness probe before the connection is ready). The `initialDelaySeconds: 0` on the livenessProbe combined with cold-start latency is the probable cause. This does not block Phase 5 but is worth noting for the report. |
| No /metrics endpoint on LifeFlow | Medium | Application-level HTTP metrics (rate, latency, error rate by route) are unavailable without source changes. Kubernetes-level metrics (CPU, memory, restarts, pod availability) are available via kube-state-metrics + cAdvisor. Document as a known limitation in the Phase 5 report. |
| PVC data loss on `minikube delete` | Low | The `minikube-hostpath` provisioner stores PVC data on the Minikube VM. `minikube delete` destroys the VM and all PVC data. For a course project this is acceptable. |
| Single-node cluster — no HA for Prometheus | Informational | Prometheus runs as a single replica. If the pod is deleted, metrics history is preserved on the PVC but scraping stops until the pod restarts. Acceptable for a development/course environment. |
| `insecure_skip_verify: true` in cAdvisor job | Informational | Minikube's kubelet uses a self-signed TLS certificate. Skipping TLS verification is standard for Minikube Prometheus setups and does not expose data outside the cluster. |

---

## 11. Digest (Files the Coder Will Touch)

### Files to Create

| Path | Content |
|---|---|
| `k8s/monitoring/namespace.yaml` | Namespace `monitoring` |
| `k8s/monitoring/rbac.yaml` | ServiceAccount `prometheus` + ClusterRole + ClusterRoleBinding |
| `k8s/monitoring/prometheus-configmap.yaml` | ConfigMap with `prometheus.yml` (scrape config from §8.3) |
| `k8s/monitoring/prometheus-pvc.yaml` | PVC `prometheus-data`, 2Gi, storageClass: standard |
| `k8s/monitoring/prometheus-deployment.yaml` | Deployment `prometheus`, image: `prom/prometheus:v2.53.0`, port 9090, mounts PVC at `/prometheus` |
| `k8s/monitoring/prometheus-service.yaml` | ClusterIP Service `prometheus`, port 9090 |
| `k8s/monitoring/kube-state-metrics-deployment.yaml` | Deployment `kube-state-metrics`, image: `registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.13.0` |
| `k8s/monitoring/kube-state-metrics-service.yaml` | ClusterIP Service `kube-state-metrics`, port 8080 |
| `k8s/monitoring/node-exporter-daemonset.yaml` | DaemonSet `node-exporter`, image: `prom/node-exporter:v1.8.2`, hostNetwork: false, mounts `/proc` and `/sys` read-only |
| `k8s/monitoring/node-exporter-service.yaml` | ClusterIP Service `node-exporter`, port 9100 |

### Files to Modify (optional — annotation patch)

| Path | Change | Risk |
|---|---|---|
| `LifeFlow/k8s/deployment.yaml` | Add `prometheus.io/scrape`, `prometheus.io/port`, `prometheus.io/path` annotations to `spec.template.metadata.annotations` | Triggers rolling restart (acceptable) |

### No Changes To

- `LifeFlow/app/` (source code) — no /metrics route
- `LifeFlow/k8s/service.yaml` — no change needed
- `LifeFlow/k8s/configmap.yaml` — no change needed
- `LifeFlow/k8s/namespace.yaml` — no change needed
- Any Secret — Prometheus accesses no credentials

### Verification Commands (after implementation)

```
# All monitoring pods running
kubectl -n monitoring get pods

# Prometheus targets — confirm up status
kubectl -n monitoring port-forward svc/prometheus 9090:9090
# then: http://localhost:9090/targets

# LifeFlow pod availability via kube-state-metrics
kubectl -n monitoring exec deploy/prometheus -- wget -qO- \
  'http://localhost:9090/api/v1/query?query=kube_pod_status_ready{namespace="lifeflow"}'

# Phase 5 report
# Write docs/phase5-prometheus-report.md after validation
```

---

## Summary

- **`/metrics` on LifeFlow: NO.** The endpoint does not exist. The source contains no metrics library. HTTP probe of `localhost:3000/metrics` returns the Next.js HTML 404 page. No source changes will be made in Phase 5.
- **Prometheus installation: raw Kubernetes manifests** in `k8s/monitoring/`, 10 files total.
- **Storage: 2Gi PVC** using the `standard` (minikube-hostpath) storage class. Dynamic provisioning is supported.
- **Scraping: Prometheus self + kubernetes-apiservers + kubernetes-cadvisor + kube-state-metrics + node-exporter + lifeflow-health (annotation-driven, up=0 expected without /metrics).** No blackbox-exporter needed.
- **RBAC: 1 ServiceAccount + 1 ClusterRole + 1 ClusterRoleBinding,** all in `k8s/monitoring/rbac.yaml`.
- **No blockers** that prevent implementation. Proceed to Phase 5 implementation.
