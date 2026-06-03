# Monitoring, Backup, DR — ArgoCD ใน Production

> "ถ้ามองไม่เห็น ไม่รู้ว่าพัง — ถ้าไม่มี backup ไม่รู้จะกู้คืนยังไง"

---

## 1. Monitoring — Prometheus Metrics

ArgoCD มี built-in Prometheus metrics endpoint ที่ `argocd-metrics:8082` และ `argocd-server-metrics:8083`

### 1.1 เปิด Metrics

> **⚠ หมายเหตุ**: metrics services (`argocd-metrics`, `argocd-server-metrics`) จะถูกสร้างเมื่อ enable ใน Helm values เท่านั้น ถ้าไม่ได้ enable จะไม่มี service เหล่านี้

```yaml
# values.yaml สำหรับ ArgoCD Helm
controller:
  metrics:
    enabled: true          # ✅ ต้อง enable
    serviceMonitor:
      enabled: true        # ถ้าใช้ Prometheus Operator
      namespace: monitoring

server:
  metrics:
    enabled: true
    serviceMonitor:
      enabled: true

repoServer:
  metrics:
    enabled: true
    serviceMonitor:
      enabled: true

redis:
  metrics:
    enabled: true
    serviceMonitor:
      enabled: true
```

### 1.2 Metrics สำคัญที่ต้อง Monitor

| Metric | ความหมาย | Alert |
|--------|----------|-------|
| `argocd_app_sync_status` | App sync status (0=Synced, 1=OutOfSync) | > 0 → Out of sync |
| `argocd_app_health_status` | Health status (0=Healthy, 1=Progressing, 2=Degraded) | = 2 → Degraded |
| `argocd_app_sync_duration_seconds` | ใช้เวลานานแค่ไหน sync | > threshold |
| `argocd_app_reconcile_count` | Reconciled กี่ครั้ง | spike → มีปัญหา |
| `argocd_cluster_api_resource_objects` | ทรัพยากรใน cluster | ดูแนวโน้ม |
| `argocd_redis_request_duration_seconds` | Redis latency | > 100ms → ช้า |

### 1.3 PrometheusRule — Alerts

```yaml
# argocd-alerts.yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: argocd-alerts
  namespace: monitoring
spec:
  groups:
    - name: argocd
      rules:
        - alert: ArgoCDAppOutOfSync
          expr: argocd_app_sync_status > 0
          for: 10m
          labels:
            severity: warning
          annotations:
            summary: "Application {{ $labels.name }} is out of sync"
            description: "App in namespace {{ $labels.dest_namespace }} has been out of sync for 10 minutes"

        - alert: ArgoCDAppDegraded
          expr: argocd_app_health_status == 2
          for: 5m
          labels:
            severity: critical
          annotations:
            summary: "Application {{ $labels.name }} is degraded"
            description: "App health is Degraded — check kubectl describe immediately"

        - alert: ArgoCDRedisDown
          expr: up{job="argocd-redis"} == 0
          for: 2m
          labels:
            severity: critical
          annotations:
            summary: "ArgoCD Redis is DOWN"

        - alert: ArgoCDHighReconcileActivity
          expr: rate(argocd_app_reconcile_count[5m]) > 5
          for: 5m
          labels:
            severity: warning
          annotations:
            summary: "High reconcile activity detected"
```

### 1.4 Grafana Dashboard

```bash
# Import Dashboard จาก Grafana.com
# Dashboard ID: 14584 — ArgoCD Overview
# URL: https://grafana.com/grafana/dashboards/14584

# หรือ import ผ่าน config
kubectl create configmap argocd-dashboard \
  --from-file=argocd-dashboard.json \
  -n monitoring
```

---

## 2. Logging

### 2.1 เพิ่ม Log Level

```yaml
# values.yaml
controller:
  logLevel: info
  logFormat: json    # ใช้ json เพื่อ parse ด้วย Loki/ELK

repoServer:
  logLevel: info
  logFormat: json

server:
  logLevel: info
  logFormat: json
```

### 2.2 ดู Log แบบ Real-Time

```bash
# Controller logs
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-application-controller -f --tail=100

# Repo server logs
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-repo-server -f --tail=100

# API server logs
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-server -f --tail=100
```

---

## 3. Backup & Restore

### 3.1 สิ่งที่ต้อง Backup

| Resource | วิธี Backup | ความสำคัญ |
|----------|------------|-----------|
| **argocd-cm** (ConfigMap) | kubectl get | ⭐⭐⭐ |
| **argocd-secret** | kubectl get (encrypted) | ⭐⭐⭐ |
| **argocd-rbac-cm** | kubectl get | ⭐⭐ |
| **argocd-notifications-cm** | kubectl get | ⭐⭐ |
| **Application CRDs** | argocd admin export | ⭐⭐⭐ |
| **Sealed Secrets Key** | kubectl get secret | ⭐⭐⭐ |

### 3.2 Backup Script

> **⚠ หมายเหตุ**: กรณีใช้ `redis` (non-HA) label เป็น `argocd-redis` ไม่ใช่ `argocd-redis-ha` — ตรวจสอบ labels ก่อนใช้

```bash
#!/bin/bash
# backup-argocd.sh — รัน cron job ทุกวัน

BACKUP_DIR="/backups/argocd/$(date +%Y-%m-%d)"
mkdir -p "$BACKUP_DIR"

echo "📦 Backing up ArgoCD..."

# 1. Backup ConfigMaps + Secrets
kubectl get configmap -n argocd -o yaml > "$BACKUP_DIR/configmaps.yaml"
kubectl get secret -n argocd -o yaml > "$BACKUP_DIR/secrets.yaml"

# 2. Backup all Applications
kubectl get applications.argoproj.io --all-namespaces -o yaml > "$BACKUP_DIR/applications.yaml"

# 3. Backup AppProjects
kubectl get appprojects.argoproj.io --all-namespaces -o yaml > "$BACKUP_DIR/appprojects.yaml"

# 4. Export ด้วย argocd admin (รวมทุกอย่าง)
# หมายเหตุ: ต้องลง argocd CLI ก่อน (`argocd` binary)
argocd admin export -n argocd > "$BACKUP_DIR/full-export.yaml"

# 5. Backup Sealed Secrets Key (สำคัญมาก!)
kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key \
  -o yaml > "$BACKUP_DIR/sealed-secrets-key.yaml"

echo "✅ Backup complete: $BACKUP_DIR"
ls -lh "$BACKUP_DIR/"

# Optional: upload to S3 / GCS
# aws s3 sync "$BACKUP_DIR" "s3://my-backups/argocd/$(date +%Y-%m-%d)/"
```

### 3.3 Restore

```bash
#!/bin/bash
# restore-argocd.sh

BACKUP_DIR="/backups/argocd/2026-05-21"

# 1. Restore ConfigMaps + Secrets
kubectl apply -f "$BACKUP_DIR/configmaps.yaml"
kubectl apply -f "$BACKUP_DIR/secrets.yaml"

# 2. Restore Sealed Secrets Key (ก่อน deploy apps!)
kubectl apply -f "$BACKUP_DIR/sealed-secrets-key.yaml"

# 3. Restore Applications
kubectl apply -f "$BACKUP_DIR/applications.yaml"

# 4. Restore AppProjects
kubectl apply -f "$BACKUP_DIR/appprojects.yaml"

# หมายเหตุ: ถ้า full-export.yaml ว่างเปล่า (argocd CLI ไม่มี) ให้ข้าม
# [ -s "$BACKUP_DIR/full-export.yaml" ] && kubectl apply -f "$BACKUP_DIR/full-export.yaml"

echo "✅ Restore complete. Check ArgoCD UI..."
```

---

## 4. Disaster Recovery (DR)

### 4.1 DR Architecture

```
Primary Cluster                    DR Cluster
┌──────────────┐                  ┌──────────────┐
│  ArgoCD HA   │                  │  ArgoCD HA   │
│  (active)    │  ── sync ──▶    │  (standby)   │
│              │                  │              │
│  Apps:       │                  │  Apps:       │
│  - frontend  │                  │  - frontend  │
│  - backend   │                  │  - backend   │
│  - database  │                  │  - database  │
└──────────────┘                  └──────────────┘
```

### 4.2 Multi-Cluster ArgoCD Setup

```bash
# 1. ติดตั้ง ArgoCD ใน DR cluster
kubectl create namespace argocd --context dr-cluster
helm install argocd argo/argo-cd \
  --namespace argocd \
  --values values-dr.yaml \
  --kube-context dr-cluster

# 2. Register DR cluster กับ GitOps repo (ใช้ ApplicationSet เดียวกัน)
# ข้อดี: Git repo เป็น single source of truth — ทั้ง 2 cluster ใช้ config เดียวกัน

# 3. Sync ทุกอย่างใน DR cluster
argocd app sync root-app --context dr-cluster
```

### 4.3 Cluster Bootstrapping — เริ่มจาก 0

```bash
#!/bin/bash
# bootstrap-cluster.sh — ตั้ง K8s cluster ใหม่จาก 0 ด้วย ArgoCD

CLUSTER_CONTEXT=$1
GITOPS_REPO="https://github.com/marine-org/gitops-config.git"

echo "🚀 Bootstrapping cluster: $CLUSTER_CONTEXT"

# 1. Install ArgoCD
kubectl create namespace argocd --context "$CLUSTER_CONTEXT"
helm install argocd argo/argo-cd \
  --namespace argocd \
  --values values-"$CLUSTER_CONTEXT".yaml \
  --kube-context "$CLUSTER_CONTEXT"

# 2. Wait for ArgoCD ready
kubectl wait --for=condition=available deployment/argocd-server \
  -n argocd --timeout=300s --context "$CLUSTER_CONTEXT"

# 3. Get initial admin password
argocd admin initial-password -n argocd --context "$CLUSTER_CONTEXT"

# 4. Login
ARGOCD_PASSWORD=$(argocd admin initial-password -n argocd --context "$CLUSTER_CONTEXT" | head -1)
argocd login argocd-server --username admin --password "$ARGOCD_PASSWORD"

# 5. Deploy root app — ที่เหลือจะถูก sync อัตโนมัติ
kubectl apply -f apps/root-app.yaml --context "$CLUSTER_CONTEXT"

echo "✅ Cluster $CLUSTER_CONTEXT bootstrapped!"
echo "   ArgoCD: https://argocd-server (get ingress IP)"
```

---

## 5. Health Dashboard — คำสั่งตรวจสุขภาพ

```bash
#!/bin/bash
# argocd-health-check.sh

echo "=== ArgoCD Health Check ==="

echo -e "\n📊 Pod Status:"
kubectl get pods -n argocd

echo -e "\n📊 App Sync Status:"
argocd app list 2>/dev/null || kubectl get applications.argoproj.io --all-namespaces

echo -e "\n📊 Degraded Apps:"
argocd app list 2>/dev/null | grep -E "Degraded|Unknown" || echo "  None"

echo -e "\n📊 Out of Sync:"
argocd app list 2>/dev/null | grep "OutOfSync" || echo "  None"

echo -e "\n📊 Redis Status:"
kubectl exec -n argocd deploy/argocd-redis -- redis-cli ping 2>/dev/null || echo "  Redis not responding"

echo -e "\n📊 Resource Usage:"
kubectl top pods -n argocd 2>/dev/null || echo "  metrics-server not available"

echo -e "\n✅ Health check complete"
```

---

## 6. Production Readiness Checklist

| ✅ | หัวข้อ | ตรวจสอบ |
|----|--------|---------|
| | Prometheus metrics enabled | `curl argocd-metrics:8082/metrics` |
| | Grafana dashboard imported | Dashboard ID: 14584 |
| | Alerts configured (OutOfSync, Degraded) | ทดสอบ: หยุด app 1 ตัว → alert? |
| | Backup cron job | รัน `backup-argocd.sh` ทุกวัน |
| | Restore tested | ทดสอบ restore ใน dev cluster |
| | DR cluster พร้อม | Sync apps ไป DR cluster |
| | Bootstrap script tested | ทดสอบ `bootstrap-cluster.sh` |
| | Log aggregation (Loki/ELK) | ดู log จากทุก component |
| | Slack/Teams notification | ทดสอบ alert → notification |

---

> 🤖 สร้างโดย marine-ai → instruction-argocd
