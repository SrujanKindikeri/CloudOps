# Phase 5 Prometheus Monitoring — Review Document
**Project:** INT334 · LifeFlow  
**Reviewer:** Automated review step  
**Date:** 2026-11-18  
**Verdict:** APPROVED

---

## Evidence Summary

### Manifest correctness

**00-namespace.yaml** — Creates `monitoring` namespace with `app.kubernetes.io/name: monitoring` label. Correct.

**01-rbac.yaml** — Three documents in one file: `ServiceAccount/prometheus` in namespace `monitoring`; `ClusterRole/prometheus` granting `get/list/watch` on `nodes`, `nodes/proxy`, `nodes/metrics`, `services`, `endpoints`, `pods`, `configmaps`, `namespaces`, and `ingresses`, plus non-resource URL access to `/metrics` and `/metrics/cadvisor`; `ClusterRoleBinding/prometheus` binding that ClusterRole to the ServiceAccount. All three required RBAC objects are present and correctly structured. The rule set covers every API resource the Prometheus scrape config exercises (endpoint role discovery, node role discovery, API server proxy path). No excess permissions beyond what service discovery and scraping require.

**02-prometheus-config.yaml** — ConfigMap `prometheus-config` in namespace `monitoring`. Contains `prometheus.yml` with global `scrape_interval: 15s` and `evaluation_interval: 15s`. Eight scrape jobs: `prometheus` (self-scrape), `kubernetes-apiservers` (endpoint role, TLS with bearer token), `kubernetes-cadvisor` (node role, API proxy path, `insecure_skip_verify: true` for Minikube self-signed cert), `kubernetes-nodes` (node role, same TLS treatment), `kube-state-metrics` (static), `node-exporter` (endpoint role, namespace-scoped), `kubernetes-pods` (annotation-driven, drops pods without `prometheus.io/scrape: "true"`), `kubernetes-service-endpoints` (annotation-driven). No secrets, credentials, or passwords appear anywhere in the config. Bearer token is sourced from the projected ServiceAccount token file at the standard in-cluster path. Config is syntactically valid YAML.

**03-storage.yaml** — PVC `prometheus-data` in `monitoring`, 2Gi, `ReadWriteOnce`, `storageClassName: standard`. Matches the investigation plan decision: dynamic provisioning with the `minikube-hostpath` standard class is supported, `emptyDir` was explicitly rejected in favour of a PVC for metric data durability across pod restarts.

**04-prometheus-deployment.yaml** — Deployment `prometheus` in `monitoring`, 1 replica, image `prom/prometheus:v2.47.2`. `serviceAccountName: prometheus` — matches the RBAC ServiceAccount. ConfigMap `prometheus-config` mounted at `/etc/prometheus` via `config-volume`. PVC `prometheus-data` mounted at `/prometheus` via `prometheus-storage`. Port 9090 named `web`. `--config.file`, `--storage.tsdb.path`, and `--web.enable-lifecycle` args match the volume mount paths. `fsGroup: 65534` / `runAsUser: 65534` matches the prom/prometheus image's default user. Readiness and liveness probes on `/-/ready` and `/-/healthy`. Resource requests (200m CPU, 400Mi memory) and limits (500m, 1Gi) are reasonable for a single-node Minikube.

**05-prometheus-service.yaml** — ClusterIP Service `prometheus` in `monitoring`, port 9090 TCP → targetPort 9090, selector `app: prometheus`. Matches Deployment pod label. Correct.

**06-kube-state-metrics.yaml** — Full RBAC stack (ServiceAccount, ClusterRole, ClusterRoleBinding) plus Deployment and Service, all in `monitoring`. ClusterRole covers the standard kube-state-metrics resource set across core, apps, batch, autoscaling, networking, storage, policy, and certificates API groups. Deployment uses `serviceAccountName: kube-state-metrics`, `runAsNonRoot: true`, `runAsUser: 65534`. Service exposes 8080 (http-metrics) and 8081 (telemetry). No secrets.

**07-node-exporter.yaml** — DaemonSet `node-exporter` in `monitoring`. Uses `hostPID: true`, `hostIPC: true`, `hostNetwork: true`, and `privileged: true` securityContext — all standard for a node-exporter DaemonSet that must access host `/proc` and `/sys`. `hostPort: 9100` is consistent with `hostNetwork: true`. `/proc`, `/sys`, and `/` are mounted read-only (except root uses `HostToContainer` mount propagation, still read-only). Service is headless (`clusterIP: None`). Service carries `prometheus.io/scrape: "true"` and `prometheus.io/port: "9100"` annotations, which is why the `kubernetes-service-endpoints` job picks it up (validation shows it at `192.168.49.2:9100`, which is the host IP, consistent with `hostNetwork: true`).

**No secrets or credentials are hard-coded in any manifest.** All TLS authentication uses the projected ServiceAccount token and CA bundle at `/var/run/secrets/kubernetes.io/serviceaccount/`.

### LifeFlow preservation

`LifeFlow/k8s/deployment.yaml` last-write timestamp is `2026-11-18 23:01:26`. The monitoring manifests were applied; no edit to the LifeFlow manifests was made by Phase 5. The file content contains no `prometheus.io/*` annotations (confirmed by grep). The investigation plan explicitly instructed the coder to skip the annotation patch because `/metrics` does not exist. The coder complied. Validation output (sections 6g and 6h) shows the LifeFlow deployment at 2/2 replicas with the same pod names and restart counts as before Phase 5 work, confirming the deployment was not restarted or modified.

The `kubectl.kubernetes.io/last-applied-configuration` annotation on the LifeFlow deployment reflects only the Phase 4 manifest; no Phase 5 annotation patch was applied to this file.

### Report sections (required 8)

1. Architecture — present (ASCII diagram with data flow description).
2. Installation Details — present (components table, storage table, RBAC table, manifest file table).
3. Scrape Configuration — present (jobs table, LifeFlow scraping decision, skip rationale).
4. Metrics Collected — present (four jobs documented with individual metric tables and PromQL examples).
5. Access Instructions — present (port-forward command, in-cluster URL, API access via `kubectl exec`).
6. Validation Results — present (sections a–i with actual `kubectl` output showing pod Running states, service IPs, RBAC objects, target query results, and LifeFlow pod status).
7. Known Limitations — present (6 items: no /metrics, PVC data loss on `minikube delete`, no metrics-server, pod restart history, no HA, `insecure_skip_verify`).
8. PASS/FAIL Summary — present (4-criterion table with PASS/N/A entries, plus additional checks table).

All eight required sections are present.

### Validation results contain actual kubectl output

Section 6a shows pod names, READY, STATUS, RESTARTS, AGE for all three monitoring pods. Section 6b shows service CLUSTER-IP and PORT values. Sections 6c–6d show RBAC object output. Section 6e shows the target status query result (8 targets, all UP). Section 6f shows the `up` metric with per-job, per-instance series. Sections 6g–6h show LifeFlow pods and deployment unchanged. Section 6i shows kube-state-metrics output for LifeFlow pods.

### PASS/FAIL summary addresses all 4 completion criteria

Criterion 1 (Prometheus pod Running): PASS with pod name evidence.  
Criterion 2 (Targets page shows LifeFlow as UP): marked N/A with justification — no `/metrics` endpoint, no direct scrape configured, documented as a known limitation.  
Criterion 3 (At least one LifeFlow metric returns data): PASS via kube-state-metrics with actual query result.  
Criterion 4 (Report exists and covers all sections): PASS.

The N/A marking for Criterion 2 is consistent with the investigation plan's conclusion and the absence of a `/metrics` endpoint confirmed by both source code audit and live probe. The original user requirement ("Monitor application availability and HTTP health") is partially met through Kubernetes-level signals; the limitation is documented.

### Storage decision consistency

Investigation plan §4 concluded: use a 2Gi PVC with the `standard` storageClass because dynamic provisioning is supported, PVC data survives `minikube stop/start`, and `emptyDir` would lose all metrics history on pod restart. `03-storage.yaml` implements exactly that. The report §2 Storage table documents the same. Known Limitation §7.2 documents the `minikube delete` caveat. Consistent throughout.

### No pre-existing LifeFlow resources overwritten

The five LifeFlow manifests under `LifeFlow/k8s/` are unchanged (confirmed by timestamp and grep). No backup was required because no file was modified. The monitoring directory `k8s/monitoring/` is entirely new (8 files, all Phase 5 creations).

---

## Findings

No blocking findings.

