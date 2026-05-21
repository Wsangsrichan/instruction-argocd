# CHANGELOG

## [v0.2.0] — 2026-05-21

### ⬆️ Upgraded
- **ArgoCD**: v2.12.0 → **v3.2.12** (support K8s 1.30)
- **Helm Chart**: 7.7.2 → **9.3.7**
- **K8s Requirement**: 1.28+ → **1.30+**

### ➕ Added
- `examples/argocd-sample-source/` — ตัวอย่าง source code แบบครบวงจร (65 files, 2,623 lines)
  - Sample app (Python Flask "hello-marine" 🐠)
  - Kustomize base + overlays (dev/staging/prod)
  - Helm chart + 4 environment value files
  - App of Apps pattern
  - Argo Rollouts (Blue/Green + Canary)
  - Infrastructure (ArgoCD HA, Ingress, TLS, SSO, RBAC)
  - Secrets (Sealed Secrets + ESO)
  - Monitoring (Prometheus + Grafana)
  - Scripts (backup, restore, bootstrap, health-check)
  - CI/CD (GitHub Actions)

### 🔍 Version Research
ตัดสินใจเลือก **v3.2.12** เพราะ:
| Version | K8s 1.30 Support | Reason |
|---------|-----------------|--------|
| v2.12.0 | ❌ | Max K8s v1.29 |
| v2.13.9 | ✅ | Last v2.x — stale (Sep 2025) |
| v3.2.12 | ✅ | Latest v3 supporting K8s 1.30 (May 13, 2026) |
| v3.4.2 | ❌ | Min K8s v1.32 — drops 1.30 |

v3.2.12 is the **best choice** for K8s 1.30 — latest v3.x with compatibility.

---

## [v0.1.0] — 2026-05-21

### Initial Release
- 8 docs (3,798 lines) — ArgoCD HA + GitOps คู่มือภาษาไทย
- Covering: Prerequisites, Installation, Configuration, GitOps Workflow, Multi-Environment, Deployment Strategies, Secret Management, Monitoring + DR

---

> 🤖 สร้างโดย marine-ai → instruction-argocd
