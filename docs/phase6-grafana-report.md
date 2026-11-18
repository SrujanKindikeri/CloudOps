# Phase 6: Grafana Monitoring Dashboards — Report
**Project:** INT334 Cloud-Native Application Deployment, Monitoring and Auto-Scaling Platform  
**Application:** LifeFlow  
**Phase:** 6 — Deploy Grafana and Build Monitoring Dashboards  
**Date:** 2026-11-19  

---

## 1. Overview

Phase 6 built on the Phase 5 Prometheus monitoring foundation by deploying Grafana in the `monitoring` namespace and provisioning three monitoring dashboards.

## 2. Infrastructure Deployed

### Grafana Components
| Resource | Name | Namespace | Description |
|---|---|---|---|
| Secret | grafana-secret | monitoring | Admin credentials |
| PersistentVolumeClaim | grafana-pvc | monitoring | 1Gi Grafana data storage |
| ConfigMap | grafana-datasource | monitoring | Prometheus datasource provisioning |
| ConfigMap | grafana-dashboard-provisioner | monitoring | Dashboard file path provisioning |
| ConfigMap | grafana-dashboards-k8s | monitoring | Kubernetes Cluster Overview dashboard JSON |
| ConfigMap | grafana-dashboards-lifeflow | monitoring | LifeFlow Application Overview dashboard JSON |
| ConfigMap | grafana-dashboards-prometheus | monitoring | Prometheus Monitoring dashboard JSON |
| Deployment | grafana | monitoring | Grafana 10.4.3, 1 replica |
| Service | grafana | monitoring | ClusterIP, port 3000 |

## 3. Manifest File Paths

All manifests are under `k8s/monitoring/grafana/`:
- `grafana-secret.yaml`
- `grafana-pvc.yaml`
- `grafana-datasource-configmap.yaml`
- `grafana-dashboard-provisioner-configmap.yaml`
- `grafana-deployment.yaml`
- `grafana-service.yaml`
- `grafana-dashboards-k8s-configmap.yaml`
- `grafana-dashboards-lifeflow-configmap.yaml`
- `grafana-dashboards-prometheus-configmap.yaml`
- `dashboards/k8s-cluster-overview.json`
- `dashboards/lifeflow-overview.json`
- `dashboards/prometheus-monitoring.json`

## 4. How to Access Grafana

Grafana is exposed as a ClusterIP service (not publicly accessible). To access from your local machine:

```bash
kubectl port-forward -n monitoring svc/grafana 3000:3000
```

Then open: http://localhost:3000  
Credentials: admin / LifeFlow@Grafana2024

## 5. Dashboard Descriptions

### Dashboard 1: Kubernetes Cluster Overview
- **Panels:** Node CPU Usage, Node Memory Usage %, Node Status (Up/Down), Cluster CPU Requests vs Allocatable, Cluster Memory Requests vs Allocatable
- **Data sources:** node-exporter (`node_*`), kube-state-metrics (`kube_*`)
- **Purpose:** Infrastructure health and resource utilization across all cluster nodes

### Dashboard 2: LifeFlow Application Overview
- **Panels:** Pod Availability, Pod Desired vs Ready, Pod Restart Count, Deployment Replica Status, Container CPU Usage, Container Memory Usage
- **Data sources:** kube-state-metrics (`kube_*`), cAdvisor (`container_*`)
- **Namespace filter:** `lifeflow`
- **Note:** No application-level metrics used — LifeFlow has no /metrics endpoint

### Dashboard 3: Prometheus Monitoring
- **Panels:** Scrape Targets Up, Scrape Targets Down, Scrape Duration, Prometheus Process Memory, Time Series Ingestion Rate, Scrape Target Status Table
- **Data sources:** Prometheus internals (`prometheus_*`, `up`, `scrape_duration_seconds`, `process_resident_memory_bytes`)
- **Purpose:** Monitor the monitoring system itself

## 6. Validation Results

Validation was performed via `kubectl` and the Grafana HTTP API (`kubectl port-forward -n monitoring svc/grafana 3002:3000`).

**Grafana pod status:**
```
NAME                      READY   STATUS    RESTARTS   AGE
grafana-747c99d94-tgs4k   1/1     Running   0          ~6m
```

**Grafana API health response:**
```json
{"commit":"0bfd547800e6eb79dc98e55844ba28194b3df002","database":"ok","version":"10.4.3"}
```

**Prometheus datasource health response:**
```json
{"status":"OK","message":"Successfully queried the Prometheus API.","details":{"application":"Prometheus","features":{"rulerApiEnabled":false}}}
```

**Dashboards loaded (3/3):**
```json
[{"title":"Kubernetes Cluster Overview"},{"title":"LifeFlow Application Overview"},{"title":"Prometheus Monitoring"}]
```

**LifeFlow pods:**
```
NAME                       READY   STATUS    RESTARTS
lifeflow-67b4d8984-qmvvv   1/1     Running   4
lifeflow-67b4d8984-thh4p   1/1     Running   4
```

**Grafana logs:** No FATAL errors. One expected `[auth.unauthorized]` entry for an unauthenticated request (normal Grafana behaviour).

### Summary Table
| Check | Result |
|---|---|
| Grafana pod Running/Ready | PASS |
| All monitoring resources healthy | PASS |
| LifeFlow 2/2 replicas | PASS |
| Grafana logs clean (no FATAL errors) | PASS |
| Grafana API health OK | PASS |
| Prometheus datasource connected | PASS |
| All 3 dashboards loaded | PASS |
| All dashboard ConfigMaps present | PASS |

## 7. Safety Constraints Honored
- LifeFlow application source code: NOT modified
- Existing Prometheus resources: NOT deleted or overwritten (backed up to `k8s/monitoring/configmap-backup-phase6.yaml`)
- Grafana: exposed via ClusterIP only (no NodePort/LoadBalancer)
- HPA and Alertmanager: NOT started
- No invented metrics: all dashboard queries use only confirmed available metrics

## 8. Phase 6 Verdict

**VERDICT: PASS**

All critical checks passed — Grafana is Running/Ready, the Prometheus datasource is connected and healthy, all three dashboards loaded successfully, and LifeFlow remains stable at 2/2 replicas.

---
*Phase 7 work should not begin until this report receives user approval.*
