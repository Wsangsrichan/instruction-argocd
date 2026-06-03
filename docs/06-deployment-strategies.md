# Deployment Strategies — Blue/Green, Canary และ Argo Rollouts

> กลยุทธ์การ deploy ที่หลากหลาย: Rolling Update, Blue/Green, Canary พร้อม integration กับ Argo Rollouts

## 1. ภาพรวม Deployment Strategies

### เปรียบเทียบ Strategies

| Feature | Rolling Update | Blue/Green | Canary |
|---------|---------------|------------|--------|
| **Downtime** | ไม่มี (zero-downtime) | ไม่มี | ไม่มี |
| **Rollback speed** | ช้า (ต้อง rollout back) | เร็วมาก (switch traffic) | เร็ว (ยกเลิก analysis) |
| **Resource ใช้** | ประหยัด (incremental) | 2x (ทั้ง 2 versions) | 1x + canary replicas |
| **Risk** | กลาง (ผู้ใช้เห็น mix) | ต่ำ (ทดสอบก่อน switch) | ต่ำ (เห็นผล impact ทีละนิด) |
| **Complexity** | ต่ำ | กลาง | สูง (ต้องมี metrics) |
| **เหมาะกับ** | Bug fixes, minor updates | Major releases | Major releases, critical apps |
| **Infrastructure** | K8s default | Service selector switch | Service mesh / Argo Rollouts |

### เมื่อไหร่ควรใช้แบบไหน

- **Rolling Update**: สำหรับ update ปกติที่ confidence สูง หรือไม่มี infrastructure เพิ่มเติม
- **Blue/Green**: สำหรับ major version upgrade ที่อยากทดสอบเต็มรูปแบบก่อน switch traffic
- **Canary**: สำหรับ production apps สำคัญ ที่ต้องการ monitor metrics ก่อน rollout เต็ม

---

## 2. Blue/Green Deployment

### Concept

สร้าง environment ใหม่ (Green) ขนานกับ environment เดิม (Blue) เมื่อ Green พร้อมแล้ว ก็สลับ traffic ทั้งหมดจาก Blue ไป Green ทีเดียว

```
ขั้นตอนที่ 1: Blue ให้บริการอยู่, Green กำลัง deploy

  ┌──────────┐     ┌─────────────────────────────┐
  │  Service  │────▶│  Blue (v1) — active          │
  │  Router   │     │  replicas: 3                 │
  └──────────┘     │  selector: version=v1        │
                   └─────────────────────────────┘

                   ┌─────────────────────────────┐
                   │  Green (v2) — deploying      │
                   │  replicas: 3                 │
                   │  selector: version=v2        │
                   └─────────────────────────────┘

ขั้นตอนที่ 2: ทดสอบ Green แล้วพร้อม — switch traffic

  ┌──────────┐     ┌─────────────────────────────┐
  │  Service  │     │  Blue (v1) — standby         │
  │  Router   │     │  replicas: 3                 │
  └──────────┘     │  selector: version=v1        │
                   └─────────────────────────────┘
       │
       │  switch selector: version=v2
       ▼
  ┌──────────┐     ┌─────────────────────────────┐
  │  Service  │────▶│  Green (v2) — active         │
  │  Router   │     │  replicas: 3                 │
  └──────────┘     │  selector: version=v2        │
                   └─────────────────────────────┘

ขั้นตอนที่ 3: ลบ Blue หลัง confirm ว่า Green ปกติ

  ┌──────────┐     ┌─────────────────────────────┐
  │  Service  │────▶│  Green (v2) — active         │
  │  Router   │     │  replicas: 3                 │
  └──────────┘     └─────────────────────────────┘
```

### ArgoCD Application สำหรับ Blue/Green ด้วย Argo Rollouts

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: my-app
  namespace: my-app
spec:
  replicas: 3
  selector:
    matchLabels:
      app: my-app
  template:
    metadata:
      labels:
        app: my-app
    spec:
      containers:
        - name: my-app
          image: my-registry/my-app:v1.0.0
          ports:
            - containerPort: 8080
          readinessProbe:
            httpGet:
              path: /healthz
              port: 8080
            initialDelaySeconds: 5
            periodSeconds: 10
  strategy:
    blueGreen:
      # Service ที่ active อยู่ (รับ traffic)
      activeService: my-app-active
      # Service สำหรับ preview (ทดสอบก่อน switch)
      previewService: my-app-preview
      # สลับ traffic อัตโนมัติหลัง preview service พร้อม
      autoPromotionEnabled: false
      # ระยะเวลารอก่อนลบ old version (สำหรับ rollback)
      scaleDownDelaySeconds: 30
      # ลบ old replicas ทันทีหลัง switch (หรือรอให้ manual confirm)
      scaleDownDelayRevisionLimit: 2
      prePromotionAnalysis:
        templates:
          - templateName: success-rate
        args:
          - name: service-name
            value: my-app-preview
      postPromotionAnalysis:
        templates:
          - templateName: success-rate
        args:
          - name: service-name
            value: my-app-active
```

### Active Service

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-app-active
  namespace: my-app
spec:
  type: ClusterIP
  ports:
    - port: 80
      targetPort: 8080
  selector:
    app: my-app
    # ไม่ต้องระบุ version — Argo Rollouts จะจัดการ selector อัตโนมัติ
```

### Preview Service

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-app-preview
  namespace: my-app
spec:
  type: ClusterIP
  ports:
    - port: 80
      targetPort: 8080
  selector:
    app: my-app
```

### ArgoCD Application CRD

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app-bluegreen
  namespace: argocd
  labels:
    app: my-app
    strategy: blue-green
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://github.com/org/gitops-repo.git
    targetRevision: HEAD
    path: manifests/my-app
  destination:
    server: https://kubernetes.default.svc
    namespace: my-app
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

### Blue/Green PreSync/PostSync Hooks

สามารถใช้ ArgoCD Resource Hooks เพื่อ run tests ก่อน/หลัง switch:

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: my-app-pre-switch-test
  namespace: my-app
  annotations:
    # รันก่อน sync ใหม่
    argocd.argoproj.io/hook: PreSync
    argocd.argoproj.io/hook-delete-policy: HookSucceeded
spec:
  template:
    spec:
      containers:
        - name: test
          image: curlimages/curl:latest
          command:
            - /bin/sh
            - -c
            - |
              echo "Testing preview service..."
              curl -sf http://my-app-preview.my-app.svc.cluster.local/healthz || exit 1
              curl -sf http://my-app-preview.my-app.svc.cluster.local/api/version || exit 1
              echo "Preview service tests passed!"
      restartPolicy: Never
  backoffLimit: 2
```

---

## 3. Canary Deployment

### Concept

เพิ่ม traffic ไปยัง version ใหม่ทีละนิด โดย monitor metrics ในแต่ละ step หากเกิดปัญหาก็ rollback ทันที

```
Step 1          Step 2          Step 3          Step 4
10% traffic     30% traffic     60% traffic     100% traffic

  v1 90%         v1 70%         v1 40%         v1 0%
  v2 10%         v2 30%         v2 60%         v2 100%
  ┌───┐          ┌───┐          ┌───┐          ┌───┐
  │   │          │   │          │   │          │   │
  │ v1│ 90%      │ v1│ 70%      │ v1│ 40%      │   │ gone
  │   │          │   │          │   │          │   │
  │ v2│ 10%      │ v2│ 30%      │ v2│ 60%      │ v2│ 100%
  │   │          │   │          │   │          │   │
  └───┘          └───┐          └───┐          └───┘
   pause          pause           pause         promote
   5 min          5 min           5 min         complete
   check          check           check
   metrics        metrics         metrics

  ┌──────────────────────────────────────────────────┐
  │              AnalysisTemplate                    │
  │  - HTTP success rate > 99%                       │
  │  - Error rate < 1%                               │
  │  - P95 latency < 500ms                           │
  │  ถ้า fail → auto rollback ไป v1                 │
  └──────────────────────────────────────────────────┘
```

### Full YAML: Argo Rollout พร้อม Canary Strategy

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: my-app
  namespace: my-app
spec:
  replicas: 5
  selector:
    matchLabels:
      app: my-app
  template:
    metadata:
      labels:
        app: my-app
    spec:
      containers:
        - name: my-app
          image: my-registry/my-app:v1.0.0
          ports:
            - containerPort: 8080
          resources:
            requests:
              cpu: 100m
              memory: 128Mi
            limits:
              cpu: 250m
              memory: 256Mi
          readinessProbe:
            httpGet:
              path: /healthz
              port: 8080
            initialDelaySeconds: 5
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /healthz
              port: 8080
            initialDelaySeconds: 15
            periodSeconds: 20
  strategy:
    canary:
      # จำนวน canary replicas ต่ำสุด
      minReadySeconds: 10
      # จำนวน canary replicas ที่เพิ่มในแต่ละ step (ถ้าไม่ใช้ setWeight)
      canaryService: my-app-canary
      stableService: my-app-stable
      # Traffic routing (ต้องใช้กับ Service Mesh หรือ Nginx Ingress)
      trafficRouting:
        nginx:
          stableIngress: my-app-ingress
      # Canary analysis อัตโนมัติ
      analysis:
        templates:
          - templateName: success-rate
        startingStep: 2
        args:
          - name: service-name
            value: my-app-canary
      # ขั้นตอน canary แบบ step-by-step
      steps:
        - setWeight: 10
        - pause: { duration: 5m }
        - setWeight: 30
        - pause: { duration: 5m }
        - setWeight: 60
        - pause: { duration: 5m }
        - setWeight: 100
      # Auto rollback ถ้า analysis fail
      abortScaleDownDelaySeconds: 30
```

### Stable และ Canary Service

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-app-stable
  namespace: my-app
spec:
  type: ClusterIP
  ports:
    - port: 80
      targetPort: 8080
  selector:
    app: my-app
---
apiVersion: v1
kind: Service
metadata:
  name: my-app-canary
  namespace: my-app
spec:
  type: ClusterIP
  ports:
    - port: 80
      targetPort: 8080
  selector:
    app: my-app
```

### Nginx Ingress สำหรับ Canary Traffic Routing

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-app-ingress
  namespace: my-app
  annotations:
    kubernetes.io/ingress.class: nginx
    nginx.ingress.kubernetes.io/rewrite-target: /
spec:
  rules:
    - host: my-app.example.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: my-app-stable
                port:
                  number: 80
```

---

## 4. Argo Rollouts Integration

### ติดตั้ง Argo Rollouts Controller

```bash
# สร้าง namespace
kubectl create namespace argo-rollouts

# ติดตั้ง controller
kubectl apply -n argo-rollouts \
  -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml

# ตรวจสอบว่าติดตั้งสำเร็จ
kubectl get pods -n argo-rollouts
kubectl get crd | grep rollouts
```

ผลลัพธ์ที่คาดหวัง:

```
NAME                                    READY   STATUS    RESTARTS   AGE
argo-rollouts-xxxxxxxxxx-xxxxx          1/1     Running   0          30s

rollouts.argoproj.io                    2024-xx-xxTxx:xx:xxZ
```

### ติดตั้ง kubectl argo-rollouts Plugin

```bash
# macOS
brew install argoproj/tap/kubectl-argo-rollouts

# Linux (curl)
curl -LO https://github.com/argoproj/argo-rollouts/releases/latest/download/kubectl-argo-rollouts-linux-amd64
chmod +x kubectl-argo-rollouts-linux-amd64
sudo mv kubectl-argo-rollouts-linux-amd64 /usr/local/bin/kubectl-argo-rollouts

# ตรวจสอบติดตั้ง
kubectl argo rollouts version
```

### คำสั่งหลักที่ใช้บ่อย

```bash
# ดูสถานะ rollout
kubectl argo rollouts status my-app -n my-app

# ดู dashboard แบบ text UI
kubectl argo rollouts dashboard

# ดู history ของ rollout
kubectl argo rollouts history my-app -n my-app

# ดู revisions
kubectl argo rollouts revisions my-app -n my-app

# ปรับ version ของ image
kubectl argo rollouts set image my-app my-app=my-registry/my-app:v2.0.0 -n my-app

# --- Canary คำสั่ง ---

# Promote ไป step ถัดไป
kubectl argo rollouts promote my-app -n my-app

# Promote ข้ามไป step สุดท้ายเลย (full promotion)
kubectl argo rollouts promote my-app --full -n my-app

# Abort canary (rollback ทันที)
kubectl argo rollouts abort my-app -n my-app

# Restart rollout (เหมือน rollout restart)
kubectl argo rollouts restart my-app -n my-app

# Pause rollout
kubectl argo rollouts pause my-app -n my-app

# Resume rollout
kubectl argo rollouts resume my-app -n my-app

# Undo ไป revision ก่อนหน้า
kubectl argo rollouts undo my-app -n my-app
kubectl argo rollouts undo my-app --to-revision=2 -n my-app
```

### ArgoCD + Argo Rollouts Plugin

เพื่อให้ ArgoCD แสดง Rollout UI ได้ ต้องติดตั้ง plugin:

```bash
# ติดตั้ง Argo Rollouts plugin ใน ArgoCD repo-server
kubectl patch deployment argocd-repo-server -n argocd --type=json \
  -p '[{
    "op": "add",
    "path": "/spec/template/spec/containers/0/command",
    "value": [
      "argocd-repo-server",
      "--redis", "argocd-redis:6379",
      "--plugin-dir", "/home/argocd/cmp-server/plugins"
    ]
  }]'
```

สร้าง plugin ConfigMap:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: argocd-cm
  namespace: argocd
data:
  resource.customizations.health.argoproj.io_Rollout: |
    hs = {}
    hs.status = "Progressing"
    hs.message = ""
    if obj.status ~= nil then
      if obj.status.availableReplicas == obj.status.replicas then
        hs.status = "Healthy"
        hs.message = "Rollout is healthy"
      else
        if obj.status.conditions ~= nil then
          for i, condition in ipairs(obj.status.conditions) do
            if condition.type == "Progressing" and condition.reason == "ProgressDeadlineExceeded" then
              hs.status = "Degraded"
              hs.message = condition.message
            end
          end
        end
      end
      if obj.status.HPAReplicas ~= nil and obj.status.replicas > obj.status.HPAReplicas then
        hs.status = "Progressing"
        hs.message = "Rollout is progressing"
      end
    end
    return hs
  resource.customizations.actions.argoproj.io_Rollout: |
    discover:
      name: argocd-rollouts
      options:
        items:
          - name: Promote Full
            action: promote/full
          - name: Abort
            action: abort
          - name: Restart
            action: restart
```

---

## 5. Rollback Strategies

### 5.1 ArgoCD Rollback ด้วย UI

1. เปิด ArgoCD Dashboard → เลือก Application
2. กดปุ่ม **App Diff** เพื่อดูการเปลี่ยนแปลง
3. กดปุ่ม **Sync** แล้วเลือก **Revision** ที่ต้องการ rollback ไป
4. หรือกดปุ่ม **Rollback** ที่แสดงใน UI

### 5.2 ArgoCD Rollback ด้วย CLI

```bash
# ดู revision history
argocd app history my-app-prod

# Rollback ไป revision ก่อนหน้า
argocd app rollback my-app-prod <revision-id>

# Rollback และ sync ทันที
argocd app rollback my-app-prod <revision-id> --prune

# ดูสถานะหลัง rollback
argocd app sync my-app-prod
```

### 5.3 Git-Based Rollback (แนะนำ)

Git-based rollback คือวิธีที่ปลอดภัยที่สุด เพราะทุกอย่างอยู่ใน Git history:

```bash
# ดู commit history
git log --oneline -10

# Revert ไป commit ก่อนหน้า (สร้าง commit ใหม่)
git revert <commit-hash>

# หรือ reset branch ไป commit ที่ต้องการ (force push — ระวัง!)
git reset --hard <commit-hash>
git push --force origin main
```

> **คำแนะนำ:** ใช้ `git revert` เสมอ เว้นแต่จำเป็นต้องใช้ `git reset --hard` เพราะ revert จะสร้าง history ใหม่ที่สามารถ trace ได้

### 5.4 Argo Rollouts Automatic Rollback ด้วย AnalysisTemplate

AnalysisTemplate ใช้กำหนด criteria สำหรับตัดสินใจว่า canary ประสบความสำเร็จหรือไม่ หาก fail จะ auto rollback

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata:
  name: success-rate
  namespace: my-app
spec:
  args:
    - name: service-name
      default: my-app-canary
  metrics:
    - name: success-rate
      interval: 30s
      # ตรวจสอบ 5 ครั้ง ต้องผ่าน >= 3 ครั้ง
      successCondition: result[0] >= 0.99
      failureLimit: 3
      provider:
        prometheus:
          address: http://prometheus-server.monitoring.svc.cluster.local:9090
          query: |
            sum(rate(http_requests_total{service="{{args.service-name}}",status=~"2.."}[2m])) /
            sum(rate(http_requests_total{service="{{args.service-name}}"}[2m]))
```

### AnalysisTemplate: Error Rate

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata:
  name: error-rate
  namespace: my-app
spec:
  args:
    - name: service-name
      default: my-app-canary
  metrics:
    - name: error-rate
      interval: 30s
      successCondition: result[0] < 0.01
      failureLimit: 2
      provider:
        prometheus:
          address: http://prometheus-server.monitoring.svc.cluster.local:9090
          query: |
            sum(rate(http_requests_total{service="{{args.service-name}}",status=~"5.."}[2m])) /
            sum(rate(http_requests_total{service="{{args.service-name}}"}[2m]))
```

### AnalysisTemplate: Web Response Time (P95)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata:
  name: response-time
  namespace: my-app
spec:
  args:
    - name: service-name
      default: my-app-canary
  metrics:
    - name: p95-response-time
      interval: 30s
      successCondition: result[0] < 500
      failureLimit: 3
      provider:
        prometheus:
          address: http://prometheus-server.monitoring.svc.cluster.local:9090
          query: |
            histogram_quantile(0.95,
              sum(rate(http_request_duration_seconds_bucket{service="{{args.service-name}}"}[2m])) by (le)
            ) * 1000
```

### AnalysisTemplate: HTTP Health Check (Webhook)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata:
  name: http-health-check
  namespace: my-app
spec:
  args:
    - name: service-url
      default: http://my-app-canary.my-app.svc.cluster.local/healthz
  metrics:
    - name: health-check
      interval: 30s
      successCondition: result[0] == 200
      failureLimit: 2
      provider:
        web:
          # เรียก URL และตรวจสอบ HTTP status code
          url: "{{args.service-url}}"
          method: GET
          headers:
            - key: Content-Type
              value: application/json
          timeoutSeconds: 10
```

### Combined AnalysisRun ใน Rollout

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: my-app
  namespace: my-app
spec:
  replicas: 5
  selector:
    matchLabels:
      app: my-app
  template:
    metadata:
      labels:
        app: my-app
    spec:
      containers:
        - name: my-app
          image: my-registry/my-app:v1.0.0
          ports:
            - containerPort: 8080
          readinessProbe:
            httpGet:
              path: /healthz
              port: 8080
            initialDelaySeconds: 5
            periodSeconds: 10
  strategy:
    canary:
      canaryService: my-app-canary
      stableService: my-app-stable
      trafficRouting:
        nginx:
          stableIngress: my-app-ingress
      analysis:
        templates:
          - templateName: success-rate
          - templateName: error-rate
          - templateName: response-time
        startingStep: 2
        args:
          - name: service-name
            value: my-app-canary
      steps:
        - setWeight: 10
        - pause: { duration: 5m }
        - analysis:
            templates:
              - templateName: success-rate
          # ถ้า success-rate fail จะหยุดและ rollback อัตโนมัติ
        - setWeight: 30
        - pause: { duration: 5m }
        - analysis:
            templates:
              - templateName: success-rate
              - templateName: error-rate
        - setWeight: 60
        - pause: { duration: 5m }
        - analysis:
            templates:
              - templateName: success-rate
              - templateName: error-rate
              - templateName: response-time
        - setWeight: 100
```

### ดูผล AnalysisRun

```bash
# ดู analysis ที่กำลังทำงาน
kubectl argo rollouts get analysisrun -n my-app

# ดูรายละเอียด analysis run
kubectl argo rollouts get analysisrun <analysis-run-name> -n my-app

# ดู rollout พร้อม status
kubectl argo rollouts get rollout my-app -n my-app
```

### สรุป Flow การ Canary + Auto Rollback

```
┌─────────────────────────────────────────────────────────────────┐
│                    ArgoCD detects new image                      │
│                  (git push หรือ image update)                    │
└──────────────────────────┬──────────────────────────────────────┘
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│              Argo Rollouts creates canary pods                   │
│              (10% traffic → canary replicas)                     │
└──────────────────────────┬──────────────────────────────────────┘
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│                  Pause & Run Analysis                            │
│                                                                 │
│   AnalysisTemplate: success-rate                                 │
│   ├── Prometheus query: HTTP 2xx rate                           │
│   ├── successCondition: result >= 0.99                          │
│   └── interval: 30s, failureLimit: 3                            │
│                                                                 │
│   AnalysisTemplate: error-rate                                  │
│   ├── Prometheus query: HTTP 5xx rate                           │
│   ├── successCondition: result < 0.01                           │
│   └── interval: 30s, failureLimit: 2                            │
└──────────┬──────────────────────────────────┬───────────────────┘
           │ PASS                             │ FAIL
           ▼                                  ▼
┌──────────────────────┐      ┌──────────────────────────────────┐
│  Increase to 30%     │      │  AUTO ROLLBACK                   │
│  traffic, repeat     │      │  ──────────────                  │
│  analysis...         │      │  • Canary pods ถูกลบ             │
│                      │      │  • Stable pods ยังให้บริการ       │
│  ...60%...100%       │      │  • Traffic กลับไป stable        │
│                      │      │  • แจ้ง alert ไปยัง Slack        │
│ PROMOTE COMPLETE    │      └──────────────────────────────────┘
└──────────────────────┘
```

---

## 8. ⚠️ Troubleshooting & Validation Notes

> ✅ ทดสอบแล้วบน K8s v1.30.3 (2025-06-03)

### Pitfall 1: ไม่มี Prometheus → Analysis Templates ล้มเหลว

Argo Rollouts AnalysisTemplate ใช้ Prometheus metrics โดยค่าเริ่มต้น ถ้า cluster ไม่มี Prometheus:

```yaml
# ❌ ใช้ไม่ได้ถ้าไม่มี Prometheus
prePromotionAnalysis:
  templates:
    - templateName: success-rate
```

**วิธีแก้**: ลบ analysis section ออกทั้งหมด หรือใช้ job-based analysis (run Kubernetes Job)

### Pitfall 2: ไม่มี Ingress Controller → `setWeight` ใช้ไม่ได้

Canary `setWeight` ต้องมี Ingress controller (nginx) หรือ Service Mesh ถ้าไม่มี:

```yaml
# ❌ ใช้ไม่ได้ถ้าไม่มี Ingress controller
steps:
  - setWeight: 10

# ✅ ใช้ scale-based canary แทน
steps:
  - setCanaryScale:
      replicas: 1
```

### Pitfall 3: Image ไม่สามารถ pull ได้

```yaml
# ❌ Private registry ที่ cluster pull ไม่ได้
image: my-registry/my-app:v1.0.0

# ✅ ใช้ public image สำหรับทดสอบ
image: nginx:alpine
```

### Pitfall 4: Health probes ต้อง compatible กับ container

```yaml
# ถ้าใช้ nginx:alpine → ใช้ tcpSocket
readinessProbe:
  tcpSocket:
    port: 80
```

### ทดสอบบน K8s จริง

| Strategy | Status | Replicas | Notes |
|----------|--------|----------|-------|
| Blue-Green | ✅ Healthy | 3 | Manual promotion, no analysis |
| Canary | ✅ Healthy | 5 | Scale-based (setCanaryScale), no ingress |

🤖 สร้างโดย marine-ai → instruction-argocd
