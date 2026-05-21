# instruction-argocd

คู่มือติดตั้ง ArgoCD แบบ HA + GitOps บน Kubernetes — ภาษาไทย

## 📚 สารบัญ

| # | หัวข้อ | คำอธิบาย |
|---|--------|----------|
| 01 | [Prerequisites](docs/01-prerequisites.md) | เตรียม cluster, kubectl, Helm, storage, ingress |
| 02 | [ติดตั้ง ArgoCD HA](docs/02-install-ha.md) | ติดตั้งด้วย Helm, ตั้งค่า HA 3 replicas, Redis HA |
| 03 | [Configuration](docs/03-configuration.md) | Ingress, TLS, SSO/OIDC, RBAC, Notifications |
| 04 | [GitOps Workflow](docs/04-gitops-workflow.md) | App of Apps, Sync Policies, Directory Structure, PR Workflow |
| 05 | [Multi-Environment](docs/05-multi-environment.md) | Dev/Staging/Prod ด้วย Kustomize + Helm |
| 06 | [Deployment Strategies](docs/06-deployment-strategies.md) | Blue/Green, Canary, Argo Rollouts |
| 07 | [Secret Management](docs/07-secret-management.md) | Sealed Secrets, External Secrets, SOPS |
| 08 | [Monitoring + DR](docs/08-monitoring-dr.md) | Prometheus, Grafana, Backup, Bootstrap |

## 🚀 Quick Start

```bash
# ติดตั้ง ArgoCD HA
kubectl create namespace argocd
helm repo add argo https://argoproj.github.io/argo-helm
helm install argocd argo/argo-cd -n argocd -f values-ha.yaml

# เข้า UI
kubectl port-forward svc/argocd-server -n argocd 8080:443
# เปิด https://localhost:8080
```

ดูรายละเอียดเต็ม: [docs/02-install-ha.md](docs/02-install-ha.md)

## 📦 ตัวอย่าง Source Code

ดูตัวอย่างโปรเจคแบบเต็มรูปแบบที่ [examples/argocd-sample-source/](examples/argocd-sample-source/) — 65 ไฟล์ที่พร้อมใช้ deploy จริง:

| หมวดหมู่ | รายละเอียด |
|----------|------------|
| **Sample App** | Python Flask app + Dockerfile (hello-marine 🐠) |
| **Kustomize** | Base + Dev/Staging/Prod overlays |
| **Helm** | Full chart + 4 environment value files |
| **App of Apps** | Root app → infrastructure apps → business apps |
| **Argo Rollouts** | Blue/Green + Canary + AnalysisTemplate |
| **ArgoCD HA** | values-ha.yaml — 3 replicas, Redis Sentinel |
| **SSO/RBAC** | Dex OIDC + role-based policies |
| **Secrets** | Sealed Secrets + External Secrets Operator |
| **Monitoring** | PrometheusRules + ServiceMonitor |
| **Scripts** | Backup, Restore, Bootstrap, Health Check |
| **CI/CD** | GitHub Actions — yamllint, kustomize, kubeconform, helm lint, gitleaks |

```bash
# ลอง build Kustomize
cd examples/argocd-sample-source
kustomize build hello-marine/kustomize/overlays/dev

# ลอง lint Helm
helm lint hello-marine/helm/
```

---

> 🤖 สร้างโดย marine-ai → instruction-argocd
> 
> 3,798 บรรทัด (docs) + 2,623 บรรทัด (examples) · 73 ไฟล์ · ภาษาไทย
