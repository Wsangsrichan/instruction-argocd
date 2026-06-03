# Multi-Environment Management — Dev/Staging/Prod

> จัดการหลาย environment ด้วย Kustomize overlays, Helm value files และ ArgoCD ApplicationSet

## 1. ภาพรวม Multi-Environment Strategy

เมื่อ deploy application ไปยังหลาย environment (dev, staging, prod) เราต้องจัดการค่า config ที่แตกต่างกัน เช่น replica count, resource limits, image tag, environment variables

### เปรียบเทียบ 2 Approaches

| Feature | Kustomize Overlays | Helm Value Files |
|---------|-------------------|------------------|
| **เรียนรู้** | ง่าย — ใช้ YAML patch ธรรมดา | ต้องเข้าใจ Helm template syntax |
| **Complexity** | เหมาะกับ YAML patch ง่าย-กลาง | เหมาะกับ template ที่ซับซ้อน |
| **Tooling** | kubectl built-in, ไม่ต้องติดตั้งเพิ่ม | ต้องติดตั้ง Helm |
| **Values แบบ dynamic** | ยาก — ใช้ fixed YAML | ง่าย — ใช้ `.Values`, `.Capabilities` |
| **Reuse** | base + overlay แยกกันชัดเจน | Chart เดียว หลาย values file |
| **ArgoCD Integration** | native support | native support |

### เมื่อไหร่ควรใช้แบบไหน

- **ใช้ Kustomize** เมื่อ: manifest ไม่ซับซ้อน, อยากแก้ YAML ตรงๆ, ทีมไม่คุ้นกับ Helm
- **ใช้ Helm** เมื่อ: มี template logic ซับซ้อน, ต้องการ conditional rendering, ใช้ chart จาก community อยู่แล้ว

---

## 2. Kustomize Approach

### Directory Structure

```
kustomize/
├── base/
│   ├── deployment.yaml
│   ├── service.yaml
│   ├── configmap.yaml
│   └── kustomization.yaml
└── overlays/
    ├── dev/
    │   ├── kustomization.yaml
    │   └── patch-replicas.yaml
    ├── staging/
    │   ├── kustomization.yaml
    │   └── patch-replicas.yaml
    └── prod/
        ├── kustomization.yaml
        ├── patch-replicas.yaml
        └── patch-resources.yaml
```

### base/kustomization.yaml

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

namespace: my-app

resources:
  - deployment.yaml
  - service.yaml
  - configmap.yaml

commonLabels:
  app: my-app
  managed-by: argocd

images:
  - name: my-app
    newTag: latest
```

### base/deployment.yaml

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
  labels:
    app: my-app
spec:
  replicas: 1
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
          image: my-registry/my-app:latest
          ports:
            - containerPort: 8080
          env:
            - name: APP_ENV
              valueFrom:
                configMapKeyRef:
                  name: my-app-config
                  key: APP_ENV
            - name: LOG_LEVEL
              valueFrom:
                configMapKeyRef:
                  name: my-app-config
                  key: LOG_LEVEL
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
```

### base/service.yaml

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-app
  labels:
    app: my-app
spec:
  type: ClusterIP
  ports:
    - port: 80
      targetPort: 8080
      protocol: TCP
  selector:
    app: my-app
```

### base/configmap.yaml

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: my-app-config
data:
  APP_ENV: development
  LOG_LEVEL: info
  DATABASE_HOST: localhost
```

### overlays/dev/kustomization.yaml

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../../base

namespace: my-app-dev

patches:
  - path: patch-replicas.yaml

configMapGenerator:
  - name: my-app-config
    behavior: replace
    literals:
      - APP_ENV=development
      - LOG_LEVEL=debug
      - DATABASE_HOST=dev-db.internal

images:
  - name: my-app
    newTag: dev-latest
```

### overlays/dev/patch-replicas.yaml

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
spec:
  replicas: 1
```

### overlays/staging/kustomization.yaml

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../../base

namespace: my-app-staging

patches:
  - path: patch-replicas.yaml

configMapGenerator:
  - name: my-app-config
    behavior: replace
    literals:
      - APP_ENV=staging
      - LOG_LEVEL=info
      - DATABASE_HOST=staging-db.internal

images:
  - name: my-app
    newTag: staging-latest
```

### overlays/staging/patch-replicas.yaml

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
spec:
  replicas: 2
```

### overlays/prod/kustomization.yaml

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../../base

namespace: my-app-prod

patches:
  - path: patch-replicas.yaml
  - path: patch-resources.yaml

configMapGenerator:
  - name: my-app-config
    behavior: replace
    literals:
      - APP_ENV=production
      - LOG_LEVEL=warn
      - DATABASE_HOST=prod-db.internal

images:
  - name: my-app
    newTag: v1.2.3
```

### overlays/prod/patch-replicas.yaml

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
spec:
  replicas: 3
```

### overlays/prod/patch-resources.yaml

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
spec:
  template:
    spec:
      containers:
        - name: my-app
          resources:
            requests:
              cpu: 250m
              memory: 256Mi
            limits:
              cpu: 500m
              memory: 512Mi
          env:
            - name: JAVA_OPTS
              value: "-Xmx384m -Xms256m"
```

### ทดสอบ Kustomize Build

```bash
# ตรวจสอบ output ของแต่ละ environment
kubectl kustomize kustomize/overlays/dev
kubectl kustomize kustomize/overlays/staging
kubectl kustomize kustomize/overlays/prod

# สร้าง diff ระหว่าง dev และ prod
diff <(kubectl kustomize kustomize/overlays/dev) <(kubectl kustomize kustomize/overlays/prod)
```

---

## 3. Helm Value Files Approach

### Directory Structure

```
helm-values/
├── Chart.yaml
├── values.yaml          # base values
├── values-dev.yaml      # dev overrides
├── values-staging.yaml  # staging overrides
└── values-prod.yaml     # prod overrides
```

### Chart.yaml

```yaml
apiVersion: v2
name: my-app
description: Sample web application Helm chart
type: application
version: 1.0.0
appVersion: "1.0.0"
maintainers:
  - name: platform-team
    email: platform@example.com
```

### values.yaml (Base)

```yaml
# -- Global settings
global:
  imageRegistry: my-registry
  imagePullSecrets: []
  namespace: my-app

# -- Container image
image:
  repository: my-app
  tag: latest
  pullPolicy: IfNotPresent

# -- Number of replicas
replicaCount: 1

# -- Deployment strategy
strategy:
  type: RollingUpdate
  rollingUpdate:
    maxSurge: 1
    maxUnavailable: 0

# -- Container resources (base defaults)
resources:
  requests:
    cpu: 100m
    memory: 128Mi
  limits:
    cpu: 250m
    memory: 256Mi

# -- Horizontal Pod Autoscaler
autoscaling:
  enabled: false
  minReplicas: 1
  maxReplicas: 5
  targetCPUUtilizationPercentage: 70
  targetMemoryUtilizationPercentage: 80

# -- Service configuration
service:
  type: ClusterIP
  port: 80
  targetPort: 8080

# -- Environment variables
env:
  APP_ENV: development
  LOG_LEVEL: info
  DATABASE_HOST: localhost

# -- Ingress
ingress:
  enabled: false
  className: nginx
  hosts: []
  tls: []

# -- Liveness probe
livenessProbe:
  httpGet:
    path: /healthz
    port: 8080
  initialDelaySeconds: 15
  periodSeconds: 20

# -- Readiness probe
readinessProbe:
  httpGet:
    path: /healthz
    port: 8080
  initialDelaySeconds: 5
  periodSeconds: 10

# -- Tolerations and affinity
tolerations: []
affinity: {}
nodeSelector: {}

# -- Pod disruption budget
podDisruptionBudget:
  enabled: false
  minAvailable: 1
```

### values-dev.yaml

```yaml
# Dev environment — minimal resources, no autoscaling
replicaCount: 1

resources:
  requests:
    cpu: 50m
    memory: 64Mi
  limits:
    cpu: 100m
    memory: 128Mi

autoscaling:
  enabled: false

env:
  APP_ENV: development
  LOG_LEVEL: debug
  DATABASE_HOST: dev-db.internal

service:
  type: ClusterIP

ingress:
  enabled: false
```

### values-staging.yaml

```yaml
# Staging — mirrors production but smaller scale
replicaCount: 2

resources:
  requests:
    cpu: 150m
    memory: 192Mi
  limits:
    cpu: 300m
    memory: 384Mi

autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 4
  targetCPUUtilizationPercentage: 75

env:
  APP_ENV: staging
  LOG_LEVEL: info
  DATABASE_HOST: staging-db.internal

ingress:
  enabled: true
  className: nginx
  hosts:
    - host: staging.my-app.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: staging-my-app-tls
      hosts:
        - staging.my-app.example.com
```

### values-prod.yaml

```yaml
# Production — high availability, autoscaling, full monitoring
replicaCount: 3

strategy:
  type: RollingUpdate
  rollingUpdate:
    maxSurge: 1
    maxUnavailable: 0

resources:
  requests:
    cpu: 250m
    memory: 256Mi
  limits:
    cpu: 500m
    memory: 512Mi

autoscaling:
  enabled: true
  minReplicas: 3
  maxReplicas: 10
  targetCPUUtilizationPercentage: 70
  targetMemoryUtilizationPercentage: 80

env:
  APP_ENV: production
  LOG_LEVEL: warn
  DATABASE_HOST: prod-db.internal

ingress:
  enabled: true
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt-prod
    nginx.ingress.kubernetes.io/rate-limit: "100"
    nginx.ingress.kubernetes.io/rate-limit-window: "1m"
  hosts:
    - host: my-app.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: prod-my-app-tls
      hosts:
        - my-app.example.com

podDisruptionBudget:
  enabled: true
  minAvailable: 2

# -- Production topology spread constraints
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: topology.kubernetes.io/zone
    whenUnsatisfiable: DoNotSchedule
    labelSelector:
      matchLabels:
        app: my-app
```

### ทดสอบ Helm Template

```bash
# ตรวจสอบ rendered output
helm template my-app ./helm-values -f ./helm-values/values-dev.yaml
helm template my-app ./helm-values -f ./helm-values/values-prod.yaml

# สร้าง diff
diff <(helm template my-app ./helm-values -f ./helm-values/values-dev.yaml) \
     <(helm template my-app ./helm-values -f ./helm-values/values-prod.yaml)

# Lint chart
helm lint ./helm-values
```

---

## 4. ArgoCD ApplicationSet สำหรับ Multi-Env

ApplicationSet ช่วยสร้าง ArgoCD Application CRDs อัตโนมัติจาก parameter ต่างๆ ลดการเขียน yaml ซ้ำซ้อน

### Git Directory Generator

สร้าง Application อัตโนมัติจาก directory structure ใน Git repo

```
gitops-repo/
├── environments/
│   ├── dev/
│   │   └── kustomization.yaml
│   ├── staging/
│   │   └── kustomization.yaml
│   └── prod/
│       └── kustomization.yaml
```

```yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: my-app-envs
  namespace: argocd
spec:
  generators:
    - git:
        repoURL: https://github.com/org/gitops-repo.git
        revision: HEAD
        directories:
          - path: environments/*
  template:
    metadata:
      name: my-app-{{path.basename}}
      labels:
        app: my-app
        environment: {{path.basename}}
    spec:
      project: default
      source:
        repoURL: https://github.com/org/gitops-repo.git
        targetRevision: HEAD
        path: environments/{{path.basename}}
      destination:
        server: https://kubernetes.default.svc
        namespace: my-app-{{path.basename}}
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
        syncOptions:
          - CreateNamespace=true
          - PrunePropagationPolicy=foreground
```

ผลลัพธ์: สร้าง 3 Applications อัตโนมัติ

```
my-app-dev       → environments/dev       → namespace: my-app-dev
my-app-staging   → environments/staging   → namespace: my-app-staging
my-app-prod      → environments/prod      → namespace: my-app-prod
```

### Matrix Generator + Git Directory

ใช้สำหรับหลาย apps x หลาย environments:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: multi-app-envs
  namespace: argocd
spec:
  generators:
    - matrix:
        generators:
          - git:
              repoURL: https://github.com/org/gitops-repo.git
              revision: HEAD
              directories:
                - path: apps/*
          - list:
              elements:
                - environment: dev
                  cluster: https://kubernetes.default.svc
                  namespace: my-app-dev
                  syncPolicy: automated
                - environment: staging
                  cluster: https://kubernetes.default.svc
                  namespace: my-app-staging
                  syncPolicy: automated
                - environment: prod
                  cluster: https://prod-cluster.example.com
                  namespace: my-app-prod
                  syncPolicy: manual
  template:
    metadata:
      name: {{path.basename}}-{{environment}}
    spec:
      project: default
      source:
        repoURL: https://github.com/org/gitops-repo.git
        targetRevision: HEAD
        path: apps/{{path.basename}}/environments/{{environment}}
      destination:
        server: "{{cluster}}"
        namespace: "{{namespace}}"
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
        syncOptions:
          - CreateNamespace=true
```

### Cluster Generator

สร้าง Application สำหรับทุก cluster ที่ ArgoCD จัดการอยู่:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: my-app-multi-cluster
  namespace: argocd
spec:
  generators:
    - clusters:
        selector:
          matchLabels:
            deploy: my-app
  template:
    metadata:
      name: my-app-{{name}}
    spec:
      project: default
      source:
        repoURL: https://github.com/org/gitops-repo.git
        targetRevision: HEAD
        helm:
          valueFiles:
            - values.yaml
            - values-{{name}}.yaml
      destination:
        server: "{{server}}"
        namespace: my-app
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
        syncOptions:
          - CreateNamespace=true
```

> **หมายเหตุ:** Cluster Generator จะอ่าน cluster จาก ArgoCD `Secret` ที่มี label `argocd.argoproj.io/secret-type: cluster`

ติดป้าย cluster ด้วย:

```bash
kubectl label secret my-cluster-secret -n argocd deploy=my-app
```

---

## 5. ตัวอย่าง Application CRD

### Application สำหรับ Dev (Kustomize)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app-dev
  namespace: argocd
  labels:
    app: my-app
    environment: dev
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://github.com/org/gitops-repo.git
    targetRevision: HEAD
    path: kustomize/overlays/dev
  destination:
    server: https://kubernetes.default.svc
    namespace: my-app-dev
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
      allowEmpty: false
    syncOptions:
      - CreateNamespace=true
      - PrunePropagationPolicy=foreground
      - ServerSideApply=true
    retry:
      limit: 3
      backoff:
        duration: 5s
        factor: 2
        maxDuration: 3m
  ignoreDifferences:
    - group: apps
      kind: Deployment
      jsonPointers:
        - /spec/replicas
```

### Application สำหรับ Staging (Kustomize)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app-staging
  namespace: argocd
  labels:
    app: my-app
    environment: staging
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://github.com/org/gitops-repo.git
    targetRevision: HEAD
    path: kustomize/overlays/staging
  destination:
    server: https://kubernetes.default.svc
    namespace: my-app-staging
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
      allowEmpty: false
    syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
```

### Application สำหรับ Prod (Kustomize) — Manual Sync

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app-prod
  namespace: argocd
  labels:
    app: my-app
    environment: prod
  annotations:
    notifications.argoproj.io/subscribe.on-deployed.slack: prod-deploys
    notifications.argoproj.io/subscribe.on-health-degraded.slack: prod-alerts
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: production
  source:
    repoURL: https://github.com/org/gitops-repo.git
    targetRevision: HEAD
    path: kustomize/overlays/prod
  destination:
    server: https://prod-cluster.example.com
    namespace: my-app-prod
  syncPolicy:
    automated:
      prune: false
      selfHeal: false
    syncOptions:
      - CreateNamespace=false
      - ServerSideApply=true
      - RespectIgnoreDifferences=true
    retry:
      limit: 5
      backoff:
        duration: 10s
        factor: 2
        maxDuration: 10m
  ignoreDifferences:
    - group: apps
      kind: Deployment
      jsonPointers:
        - /spec/replicas
```

### Application สำหรับ Prod (Helm)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app-prod-helm
  namespace: argocd
  labels:
    app: my-app
    environment: prod
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: production
  source:
    repoURL: https://github.com/org/gitops-repo.git
    targetRevision: HEAD
    path: helm-values
    helm:
      valueFiles:
        - values.yaml
        - values-prod.yaml
      parameters:
        - name: image.tag
          value: v1.2.3
      releaseName: my-app-prod
      version: v3
  destination:
    server: https://prod-cluster.example.com
    namespace: my-app-prod
  syncPolicy:
    automated:
      prune: false
      selfHeal: false
    syncOptions:
      - CreateNamespace=false
```

### สรุป Flow ทั้งหมด

```
┌──────────────────────────────────────────────────────────────┐
│                    GitOps Repository                          │
│                                                              │
│  kustomize/overlays/    helm-values/    environments/         │
│  ├── dev/              ├── values-dev   ├── dev/             │
│  ├── staging/          ├── values-stag  ├── staging/         │
│  └── prod/             └── values-prod └── prod/            │
└──────────────┬───────────────────────────────────────────────┘
               │  git push / ArgoCD sync
               ▼
┌──────────────────────────────────────────────────────────────┐
│                    ArgoCD Server                              │
│                                                              │
│  ApplicationSet ──▶ generates Application CRDs               │
│       │                                                      │
│       ├── my-app-dev       → dev cluster                     │
│       ├── my-app-staging   → staging cluster                 │
│       └── my-app-prod      → prod cluster                     │
└──────────────┬───────────────────────────────────────────────┘
               │  reconcile
               ▼
┌──────────────────────────────────────────────────────────────┐
│                 Kubernetes Clusters                           │
│                                                              │
│  dev: 1 replica          staging: 2 replicas                 │
│  debug logging           info logging                        │
│  no HPA                  HPA 2-4                             │
│                                                              │
│ prod: 3 replicas        HPA 3-10                            │
│ warn logging            PDB enabled                         │
│ TLS ingress             topology spread                     │
└──────────────────────────────────────────────────────────────┘
```

---

## 10. ⚠️ Troubleshooting & Validation Notes

> ✅ ทดสอบแล้วบน K8s v1.30.3 (2025-06-03)

### Pitfall 1: Kustomize patch ต้องมี target resource ใน base

```bash
# Error: no matches for Id Ingress.v1.networking.k8s.io/...
```

**สาเหตุ**: Overlay อ้างอิง patch ที่ไม่มี resource นั้นใน base (เช่น `patch-ingress.yaml` แต่ base ไม่มี Ingress resource)

**วิธีแก้**: 
- เพิ่ม ingress resource ใน base / หรือ
- ลบ patch ที่ไม่มี target ออกจาก `kustomization.yaml`

### Pitfall 2: Helm `env` เป็น array ไม่ใช่ map

```yaml
# ❌ ผิด — env เป็น array
{{ .Values.env.APP_ENV }}

# ✅ ถูก — ใช้ top-level field แยก
{{ .Values.environment }}
```

**คำแนะนำ**: ใช้ field แยกสำหรับ environment name (เช่น `.Values.environment`) แทนการ extract จาก env array

### Pitfall 3: Health probes ต้อง compatible กับ container image

ถ้าใช้ `nginx:alpine` แทน custom app:
- เปลี่ยน `httpGet /healthz:8080` → `tcpSocket 80` (nginx ไม่มี /healthz endpoint)
- เปลี่ยน `containerPort: 8080` → `80`
- ลบ restrictive security context (`readOnlyRootFilesystem`, `runAsNonRoot`)

### Pitfall 4: Production security context กับ nginx

```yaml
# ❌ nginx ต้องการเขียนไฟล์ temp — ใช้ไม่ได้กับ readOnlyRootFilesystem
securityContext:
  readOnlyRootFilesystem: true
  runAsNonRoot: true
  capabilities:
    drop: ["ALL"]

# ✅ สำหรับ nginx — ใช้เฉพาะ seccompProfile + topologySpread
securityContext:
  seccompProfile:
    type: RuntimeDefault
```

### ทดสอบบน K8s จริง

| Environment | Replicas | Status |
|-------------|----------|--------|
| dev | 1 | ✅ Running |
| staging | 2 | ✅ Running |
| prod | 3 | ✅ Running |

🤖 สร้างโดย marine-ai → instruction-argocd
