# 🚀 ArgoCD Sample Source — GitOps on Kubernetes

> ตัวอย่าง source code แบบครบวงจรสำหรับ ArgoCD HA + GitOps  
> สร้างตาม instruction-argocd — พร้อมใช้กับ `/marine-pilot`

## 📁 Project Structure

```
argocd-sample-source/
├── hello-marine/                # 🐳 Sample Application (Python + Docker)
│   ├── src/                     # Source code
│   ├── kustomize/               # Kustomize base + overlays (dev/staging/prod)
│   ├── helm/                    # Helm chart + values files
│   └── rollouts/                # Argo Rollouts (Blue/Green, Canary)
├── apps/                        # 🎯 GitOps App of Apps
│   ├── root-app.yaml
│   ├── infrastructure/          # Cluster-level apps
│   └── applications/           # Business apps
├── infrastructure/              # ⚙️ ArgoCD Setup
│   ├── argocd/                  # HA values, Ingress, RBAC, SSO
│   └── scripts/                 # Backup, Restore, Bootstrap, Health Check
├── secrets/                     # 🔐 Sealed Secrets examples
├── monitoring/                  # 📊 Prometheus + Grafana
└── .github/workflows/           # 🔄 CI/CD — GitOps validation
```

## 🎯 Features

| Feature | Files |
|---------|-------|
| **Sample App** | Python Flask app + Dockerfile + K8s manifests |
| **Kustomize** | Base + Dev/Staging/Prod overlays |
| **Helm** | Full chart + 3 value files |
| **App of Apps** | Root app → child apps pattern |
| **Argo Rollouts** | Blue/Green + Canary strategies |
| **ArgoCD HA** | values-ha.yaml — 3 replicas, Redis Sentinel |
| **SSO/RBAC** | Dex OIDC + role-based policies |
| **Secrets** | Sealed Secrets + ESO examples |
| **Monitoring** | PrometheusRules + Grafana dashboard |
| **DR** | Bootstrap script + backup/restore |
| **CI/CD** | GitHub Actions validate YAML + Kustomize + kubeconform |

## 🚀 Quick Start

```bash
# 1. ใช้ marine-pilot สร้าง plan
/marine-pilot plan argocd-sample-source

# 2. Execute plan
/marine-pilot implement phase 1

# หรือ deploy ด้วยตนเอง:
# ติดตั้ง ArgoCD HA
kubectl create namespace argocd
helm install argocd argo/argo-cd -n argocd -f infrastructure/argocd/values-ha.yaml

# Deploy root app
kubectl apply -f apps/root-app.yaml
```

---

> 🤖 สร้างโดย marine-ai → instruction-argocd
