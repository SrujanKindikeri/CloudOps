# Deployment Readiness Audit — Monitoring Stack

**Date:** 2026-11-18 (audit run against manifests at this revision)
**Auditor:** Kiro read-only investigation
**Scope:** `k8s/monitoring/` manifests only. No cluster changes made.

---

## Summary

The monitoring stack manifests are **mostly deployment-ready** with one blocking gap and one recommended fix before applying:

| # | Check | Status |
|---|-------|--------|
| 1 | `rule_files` stanza in Prometheus ConfigMap | ❌ **MISSING** |
| 2 | `prometheus-alert-rules` volume mount in Prometheus Deployment | ❌ **MISSING** |
| 3 | `alerting.alertmanagers` block in Prometheus config | ❌ **MISSING** |
| 4 | Alertmanager Service name/namespace/port match | ✅ Consistent (but blocked by #3) |
| 5 | `LifeFlowHighRestartRate for:` value | ⚠️ Currently `0m` — should be `2m` |
| 6 | Manifest inventory & resource collision risk | ✅ No broad/shared resources; one stale backup file to note |
| 7 | Prometheus Deployment rollout impact | ✅ 1 replica, no rollingUpdate override |

**Items 1, 2, and 3 must be fixed before applying.** Together they mean alert rules are defined but Prometheus will never load or evaluate them, and will never forward firing alerts to Alertmanager. Item 5 is a low-noise improvement that should be applied at the same time.

---

## Detailed Findings

### 1. `rule_files` stanza in Prometheus ConfigMap

**Result: MISSING ❌**

File: `k8s/monitoring/02-prometheus-config.yaml`

The `prometheus.yml` embedded in the `prometheus-config` ConfigMap contains only `global` and `scrape_configs` sections. There is no `rule_files` stanza anywhere in the document. Prometheus therefore has no knowledge of the alert-rules ConfigMap, and rule evaluation never starts.

Required addition:
```yaml
rule_files:
  - /etc/prometheus/rules/*.yaml
```
(The exact path must match the volume mount added in item 2.)

---

### 2. `prometheus-alert-rules` volume mount in Prometheus Deployment

**Result: MISSING ❌**

File: `k8s/monitoring/04-prometheus-deployment.yaml`

The Prometheus Deployment mounts exactly two volumes:

```yaml
volumeMounts:
  - name: config-volume       # → /etc/prometheus   (prometheus-config ConfigMap)
    mountPath: /etc/prometheus
  - name: prometheus-storage  # → /prometheus        (PVC)
    mountPath: /prometheus

volumes:
  - name: config-volume
    configMap:
      name: prometheus-config
  - name: prometheus-storage
    persistentVolumeClaim:
      claimName: prometheus-data
```

The `prometheus-alert-rules` ConfigMap (defined in `08-alerting-rules.yaml`) is never referenced here. The rules file will not be present inside the container at runtime.

Required additions:

Under `volumeMounts`:
```yaml
- name: alert-rules-volume
  mountPath: /etc/prometheus/rules
  readOnly: true
```

Under `volumes`:
```yaml
- name: alert-rules-volume
  configMap:
    name: prometheus-alert-rules
```

---

### 3. `alerting.alertmanagers` block in Prometheus configuration

**Result: MISSING ❌**

File: `k8s/monitoring/02-prometheus-config.yaml`

The embedded `prometheus.yml` has no `alerting:` section. Without this, Prometheus evaluates rules in isolation but never pushes fired alerts to Alertmanager.

Required addition (at the top level of `prometheus.yml`, alongside `global:` and `scrape_configs:`):
```yaml
alerting:
  alertmanagers:
    - static_configs:
        - targets:
            - alertmanager.monitoring.svc.cluster.local:9093
```

---

### 4. Alertmanager Service name, namespace, and port consistency

**Result: CONSISTENT ✅** (blocked by item 3 until alertmanagers config is added)

File: `k8s/monitoring/09-alertmanager.yaml`

The Alertmanager Service is defined as:
```yaml
metadata:
  name: alertmanager
  namespace: monitoring
spec:
  ports:
    - name: web
      port: 9093
      targetPort: 9093
```

The recommended `alertmanagers` target from item 3 — `alertmanager.monitoring.svc.cluster.local:9093` — resolves to this exact Service (name=`alertmanager`, namespace=`monitoring`, port=`9093`). Once item 3 is added, the wiring is complete with no further changes needed to the Alertmanager manifest.

---

### 5. `LifeFlowHighRestartRate for:` field

**Result: NEEDS CHANGE ⚠️**

File: `k8s/monitoring/08-alerting-rules.yaml`, rule `LifeFlowHighRestartRate`

```yaml
- alert: LifeFlowHighRestartRate
  expr: |
    increase(kube_pod_container_status_restarts_total{namespace="lifeflow", container="lifeflow"}[15m])
      > 5
  for: 0m          # ← current value
```

`for: 0m` means the alert fires immediately the first time the expression is true, with no sustained-condition check. This produces false positives during pod cold starts and rolling updates. Change it to `for: 2m` to require the restart rate to remain elevated for two minutes before firing.

**Recommended change:**
```yaml
  for: 2m
```

No other rules have `for: 0m`; all others specify `3m` or `5m`.

---

### 6. Manifest inventory and resource collision risk

**Result: LOW RISK ✅ — with one file to note**

#### Monitoring stack manifests (`k8s/monitoring/`)

| File | Kind(s) | Name(s) | Namespace | Collision risk |
|------|---------|---------|-----------|----------------|
| `00-namespace.yaml` | Namespace | `monitoring` | cluster-scoped | Low — creates new NS |
| `01-rbac.yaml` | ServiceAccount, ClusterRole, ClusterRoleBinding | `prometheus` | monitoring / cluster | Low — names are specific |
| `02-prometheus-config.yaml` | ConfigMap | `prometheus-config` | monitoring | Low |
| `03-storage.yaml` | PersistentVolumeClaim | `prometheus-data` | monitoring | Low |
| `04-prometheus-deployment.yaml` | Deployment | `prometheus` | monitoring | Low |
| `05-prometheus-service.yaml` | Service | `prometheus` | monitoring | Low |
| `06-kube-state-metrics.yaml` | ServiceAccount, ClusterRole, ClusterRoleBinding, Deployment, Service | `kube-state-metrics` | monitoring / cluster | Low — names are specific |
| `07-node-exporter.yaml` | DaemonSet, Service | `node-exporter` | monitoring | Low |
| `08-alerting-rules.yaml` | ConfigMap | `prometheus-alert-rules` | monitoring | Low |
| `09-alertmanager.yaml` | ConfigMap, Deployment, Service | `alertmanager-config`, `alertmanager` | monitoring | Low |

The ClusterRole and ClusterRoleBinding resources (`prometheus`, `kube-state-metrics`) are cluster-scoped and use specific names that are unlikely to collide with pre-existing resources unless a previous version of this stack was partially applied. Apply `01-rbac.yaml` and `06-kube-state-metrics.yaml` with `kubectl apply` (not `create`) to safely overwrite any stale prior versions.

#### File to note: `configmap-backup-phase6.yaml`

This file is a `List` containing two items exported from a live cluster:

1. `kube-root-ca.crt` (ConfigMap, namespace `monitoring`) — a cluster-managed CA bundle. Applying this file would overwrite the cluster-managed copy with a snapshot value. **Do not apply this file.** It is a backup artifact and not part of the deployment sequence.
2. `prometheus-config` (ConfigMap, namespace `monitoring`) — a snapshot of the Phase 6 config, which lacks `rule_files` and `alerting`. Applying it would overwrite the current `02-prometheus-config.yaml` fixes.

**Recommendation:** exclude `configmap-backup-phase6.yaml` from any `kubectl apply -f .` invocation. Apply only files `00` through `09` explicitly, in order, or use a kustomization that lists them.

#### Grafana manifests (`k8s/monitoring/grafana/`)

Ten additional manifests exist under the `grafana/` subdirectory (Deployment, Service, PVC, Secrets, ConfigMaps for dashboards and datasources). These are scoped to the `monitoring` namespace and use names prefixed with `grafana-`. No collision risk beyond the same namespace.

---

### 7. Prometheus Deployment rollout impact

**Result: MINIMAL IMPACT ✅**

File: `k8s/monitoring/04-prometheus-deployment.yaml`

| Field | Value |
|-------|-------|
| `spec.replicas` | `1` |
| `spec.strategy` | not specified — defaults to `RollingUpdate` |
| `spec.strategy.rollingUpdate.maxUnavailable` | not set — Kubernetes default is `25%` (rounded down to `0` for a single-replica deployment) |
| `spec.strategy.rollingUpdate.maxSurge` | not set — Kubernetes default is `25%` (rounded up to `1` for a single-replica deployment) |
| `spec.containers[0].image` | `prom/prometheus:v2.47.2` |

With a single replica and default rolling update strategy, the rollout will:
1. Start one new pod (`maxSurge=1`).
2. Wait for it to pass the readiness probe (`initialDelaySeconds: 10`, `periodSeconds: 10`).
3. Terminate the old pod (`maxUnavailable=0` effective, so old pod is not removed until new one is ready).

Scrape gap: Prometheus will be unavailable between the old pod terminating and the new pod becoming ready — typically 10–30 seconds. TSDB data is preserved on the PVC (`prometheus-data`). No data loss is expected.

If the Prometheus pod already exists in the cluster and the ConfigMap changes (items 1–3 above) are applied, Prometheus must be reloaded or restarted to pick up the new config. The `--web.enable-lifecycle` flag is set, so a `POST /-/reload` call after applying is preferable to a pod restart — it avoids a full scrape-gap outage.

---

## Recommendations Before Deployment

Apply all four of these changes before running `kubectl apply`:

**R1 — Add `rule_files` to `02-prometheus-config.yaml`** (blocks rule evaluation)

Add under `global:` in `prometheus.yml`:
```yaml
rule_files:
  - /etc/prometheus/rules/*.yaml
```

**R2 — Add alert-rules volume to `04-prometheus-deployment.yaml`** (blocks rule evaluation)

Add to `volumeMounts`:
```yaml
- name: alert-rules-volume
  mountPath: /etc/prometheus/rules
  readOnly: true
```
Add to `volumes`:
```yaml
- name: alert-rules-volume
  configMap:
    name: prometheus-alert-rules
```

**R3 — Add `alerting` block to `02-prometheus-config.yaml`** (blocks alert delivery)

Add at top level of `prometheus.yml`:
```yaml
alerting:
  alertmanagers:
    - static_configs:
        - targets:
            - alertmanager.monitoring.svc.cluster.local:9093
```

**R4 — Change `LifeFlowHighRestartRate for:` in `08-alerting-rules.yaml`** (noise reduction)

```yaml
  for: 2m   # was: 0m
```

**R5 — Exclude `configmap-backup-phase6.yaml` from apply** (data integrity)

Do not include this file when applying the stack. Apply manifests `00` through `09` explicitly.

---

## Deployment Checklist

- [ ] R1 applied: `rule_files` stanza added to `02-prometheus-config.yaml`
- [ ] R2 applied: `prometheus-alert-rules` volume and volumeMount added to `04-prometheus-deployment.yaml`
- [ ] R3 applied: `alerting.alertmanagers` block added to `02-prometheus-config.yaml`
- [ ] R4 applied: `LifeFlowHighRestartRate for: 2m` in `08-alerting-rules.yaml`
- [ ] R5 confirmed: `configmap-backup-phase6.yaml` excluded from apply
- [ ] Apply order followed: `00` → `01` → `02` → `03` → `04` → `05` → `06` → `07` → `08` → `09`
- [ ] After apply: `POST http://<prometheus>/-/reload` to hot-reload config (avoids full pod restart)
- [ ] Verify rules loaded: check Prometheus UI → Status → Rules for `lifeflow` group
- [ ] Verify alertmanager target: check Prometheus UI → Status → Runtime & Build Info → Alertmanagers

**Awaiting your explicit approval before any manifests are applied.**
