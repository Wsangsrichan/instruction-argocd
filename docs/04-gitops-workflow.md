# GitOps Workflow — App of Apps, Sync Policies, Directory Structure

> ArgoCD ไม่ใช่แค่ CI/CD tool — มันคือหัวใจของ GitOps workflow ที่ Git เป็น Single Source of Truth

---

## 1. GitOps Principles (4 ข้อ)

```
1. Declarative — ทุกอย่างประกาศเป็น YAML/JSON ใน Git
2. Versioned + Immutable — Git history คือ audit trail
3. Pulled Automatically — ArgoCD ดึงจาก Git ไม่ใช่ push จาก CI
4. Continuously Reconciled — Self-healing: แก้ของจริงให้ตรงกับ Git เสมอ
```

**Workflow:**

```
Developer → git push → Git Repo → ArgoCD detect change → Sync to Cluster
                                              ↕
                              ถ้ามี manual แก้ใน cluster? → ArgoCD revert กลับ
                              (self-heal)
```

---

## 2. App of Apps Pattern

pattern นี้ให้ ArgoCD ใช้ Application แรก (root app) ไปจัดการ Application ลูกๆ ทั้งหมด — เหมือน **bootstrap** ที่ manage ตัวเองได้

### 2.1 ภาพรวม

```
ArgoCD (cluster)
  └── Root App (apps/)
        ├── App: ingress-nginx
        ├── App: cert-manager
        ├── App: monitoring (Prometheus + Grafana)
        ├── App: my-frontend (dev)
        ├── App: my-frontend (staging)
        └── App: my-frontend (prod)
```

### 2.2 Root Application

```yaml
# apps/root-app.yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: root-app
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/marine-org/gitops-config.git
    targetRevision: main
    path: apps/
    directory:
      recurse: true
      jsonnet: {}
  destination:
    server: https://kubernetes.default.svc
    namespace: argocd
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

### 2.3 Child Application

```yaml
# apps/my-frontend-dev.yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-frontend-dev
  namespace: argocd
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://github.com/marine-org/my-frontend.git
    targetRevision: main
    path: kustomize/overlays/dev
  destination:
    server: https://kubernetes.default.svc
    namespace: dev
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
      - PrunePropagationPolicy=foreground
```

```bash
# Deploy root app ครั้งเดียว
kubectl apply -f apps/root-app.yaml

# หลังจากนี้ ทุก child app ถูก manage อัตโนมัติ
# เพียงแค่ add YAML file ใน apps/ → ArgoCD จะ sync ให้
```

---

## 3. GitOps Directory Structure

### 3.1 Single Repo (Monorepo GitOps)

```
gitops-config/
├── apps/                     # App of Apps (root + children)
│   ├── root-app.yaml
│   ├── infrastructure/       # Cluster-level tools
│   │   ├── ingress-nginx.yaml
│   │   ├── cert-manager.yaml
│   │   └── monitoring.yaml
│   └── applications/         # Business apps
│       ├── frontend-dev.yaml
│       ├── frontend-staging.yaml
│       └── frontend-prod.yaml
├── clusters/                 # Per-cluster config
│   ├── dev/
│   │   └── values.yaml
│   └── prod/
│       └── values.yaml
└── infrastructure/           # Terraform / Crossplane
    └── terraform/
```

### 3.2 App Repo (แยก repo ต่อ application)

```
my-frontend/
├── kustomize/
│   ├── base/                 # Shared manifests
│   │   ├── deployment.yaml
│   │   ├── service.yaml
│   │   ├── ingress.yaml
│   │   └── kustomization.yaml
│   └── overlays/
│       ├── dev/
│       │   ├── kustomization.yaml
│       │   └── replica-count.yaml
│       ├── staging/
│       └── prod/
├── helm/
│   ├── Chart.yaml
│   ├── values.yaml
│   ├── values-dev.yaml
│   └── values-prod.yaml
└── .argocd-source.yaml       # ArgoCD source annotation
```

---

## 4. Sync Policies

### 4.1 Auto-Sync vs Manual Sync

| Policy | Behavior | ใช้เมื่อ |
|--------|----------|---------|
| **Manual** (default) | ต้องกด Sync ใน UI หรือ `argocd app sync` | Production ที่ต้องการ approve |
| **Auto-Sync** | Sync ทันทีเมื่อ detect change | Dev/staging |
| **Self-Heal** | ถ้ามีคน manual แก้ใน cluster → revert กลับ | ทุก environment (Git truth) |
| **Prune** | ลบ resource ที่ถูกลบออกจาก Git | ใช้คู่กับ self-heal |

### 4.2 Sync Wave (ลำดับการ deploy)

```yaml
# ใช้ annotation กำหนดลำดับ sync
metadata:
  annotations:
    argocd.argoproj.io/sync-wave: "0"  # ติดก่อน (เลขน้อย = ก่อน)
```

```
Wave -1: Namespace, CRDs
Wave  0: Secrets, ConfigMaps, Storage
Wave  1: Database, StatefulSets
Wave  2: Deployments, Services
Wave  3: Ingress, NetworkPolicy
Wave  4: HorizontalPodAutoscaler
Wave  5: Post-deploy jobs
```

```bash
# ดูว่า wave ไหนติด
argocd app get my-app --show-operation
```

### 4.3 Sync Windows (ห้าม deploy ช่วงเวลาหนึ่ง)

```yaml
# ใน ArgoCD AppProject หรือ Application
spec:
  syncWindows:
    - kind: deny
      schedule: "0 6 * * 1-5"     # ห้าม deploy จันทร์-ศุกร์ 6 โมงเช้า
      duration: 12h                # เป็นเวลา 12 ชั่วโมง
      applications:
        - prod-*
      manualSync: false             # manual sync ก็ห้าม
```

---

## 5. PR-Based GitOps Workflow

```
1. Developer สร้าง branch → แก้ YAML
2. เปิด PR → CI รัน lint + dry-run
        │
   ┌────▼────┐
   │ CI Jobs │
   │ • yamllint
   │ • kubeval/kubeconform
   │ • kubectl diff (dry-run)
   │ • ArgoCD diff preview
   └────┬────┘
        │
3. Review + Approve → Merge to main
4. ArgoCD detect change → Auto-sync
5. Notification → Slack/Teams
```

### 5.1 GitHub Actions — Validate YAML

```yaml
# .github/workflows/gitops-validate.yaml
name: Validate GitOps
on:
  pull_request:
    paths:
      - 'apps/**'
      - 'clusters/**'

jobs:
  validate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Setup Kustomize
        run: |
          curl -sL https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv5.4.0/kustomize_v5.4.0_linux_amd64.tar.gz | tar xz
          sudo mv kustomize /usr/local/bin/

      - name: Lint YAML
        run: |
          pip install yamllint
          yamllint -c .yamllint apps/

      - name: Kustomize Build (dry-run)
        run: |
          find apps/ -name kustomization.yaml -exec dirname {} \; | while read dir; do
            echo "=== Building $dir ==="
            kustomize build "$dir" > /dev/null
          done

      - name: Kubeconform Validate
        run: |
          curl -sL https://github.com/yannh/kubeconform/releases/download/v0.6.6/kubeconform-linux-amd64.tar.gz | tar xz
          ./kubeconform -summary -strict apps/
```

---

## 6. Multi-Cluster GitOps

### 6.1 Architecture

```
Git Repo (Single Source of Truth)
        │
   ┌────┴────┬─────────┐
   ▼         ▼         ▼
Cluster A  Cluster B  Cluster C
(dev)      (staging)  (prod, DR)
```

### 6.2 ApplicationSet — Generator สำหรับ Multi-Cluster

```yaml
# apps/applicationset-clusters.yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: frontend-multi-cluster
  namespace: argocd
spec:
  generators:
    - list:
        elements:
          - cluster: dev
            url: https://dev-cluster.example.com
            namespace: dev
          - cluster: staging
            url: https://staging-cluster.example.com
            namespace: staging
          - cluster: prod
            url: https://prod-cluster.example.com
            namespace: prod
  template:
    metadata:
      name: 'frontend-{{cluster}}'
    spec:
      project: default
      source:
        repoURL: https://github.com/marine-org/my-frontend.git
        targetRevision: main
        path: 'kustomize/overlays/{{cluster}}'
      destination:
        server: '{{url}}'
        namespace: '{{namespace}}'
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
```

---

## 7. Best Practices

| # | Practice | คำอธิบาย |
|---|----------|----------|
| 1 | **One App per directory** | แต่ละ Application มี path ของตัวเอง — จัดการง่าย |
| 2 | **App of Apps** | Root app จัดการทุกอย่าง ไม่ต้อง apply เองทีละ app |
| 3 | **Kustomize/Helm** | ใช้ template tool ไม่เขียน YAML ซ้ำ |
| 4 | **ไฟล์เล็ก + modular** | แยกไฟล์ตาม resource type |
| 5 | **Sync Windows** | ป้องกัน deploy ในช่วง maintenance |
| 6 | **PR = Deploy** | ไม่ push ตรง main — review ก่อน |
| 7 | **Sealed Secrets** | ไม่ commit secrets plain text |
| 8 | **Health Checks** | ทุก app ต้องมี liveness/readiness probe |

---

> 🤖 สร้างโดย marine-ai → instruction-argocd
