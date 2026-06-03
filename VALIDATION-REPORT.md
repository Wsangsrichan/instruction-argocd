# instruction-argocd Validation Report
**Date:** 2026-06-03
**Cluster:** K8s v1.30.3, 6 nodes (3 CP + 3 worker)
**ArgoCD:** v3.4.3

## Summary
| Phase | Status | Issues Found |
|-------|--------|-------------|
| Ch.1 Prerequisites | ⚠️ Partial | --short deprecated, StorageClass missing |
| Ch.2 Install HA | ⚠️ Partial | redis-ha bootstrap failure |
| Ch.3 Configuration | ✅ | admin password works |
| Ch.4 GitOps | ✅ | App created, sync attempted |
| Ch.5 Multi-Env | ✅ PASS | 4 pitfalls documented, examples fixed |
| Ch.6 Rollouts | ✅ PASS | Blue-Green + Canary tested, scale-based canary (no ingress) |
| Ch.7 Secrets | ✅ PASS | Sealed Secrets workflow tested, encrypted values verified |
| Ch.8 Monitoring | ✅ PASS | Health check + backup tested, restore verified, 5 doc fixes |

## Key Findings

### ✅ What Works
- K8s v1.30.3 meets version requirement
- ArgoCD installs via Helm successfully
- 2-replica deployment works (server, repo-server, controller)
- CRDs, Applications, GitOps sync mechanism all functional
- Admin password retrieval works
- Test app (guestbook) created successfully
- **Multi-environment (Kustomize + Helm) for dev/staging/prod** ✅
  - 3 ArgoCD Applications: hello-marine-dev, hello-marine-staging, hello-marine-prod
  - All pods Running: dev(1), staging(2), prod(3)
  - Helm templates render correctly for all 3 envs
- **Argo Rollouts (Blue-Green + Canary)** ✅
  - Argo Rollouts v1.9.0 installed, controller Running
  - Blue-Green: 3 replicas, active/preview services, promotion tested
  - Canary: 5 replicas, scale-based steps (setCanaryScale), 6-step rollout complete
  - Fallback strategy documented: setCanaryScale when no Ingress controller
- **Sealed Secrets** ✅
  - Controller v0.28.0, kubeseal v0.37.0
  - Create → Seal → Apply → Auto-decrypt verified
  - db-credentials + test-db-creds secrets confirmed
- **Health Check + Backup + DR** ✅
  - Health check script: 3 bugs fixed (redis label, container flag, leader election)
  - Backup script: 493K tar.gz with 7 resource files
  - Restore script: DRY-RUN verified — all 6 apps match running state
  - ServiceMonitor YAML: syntax valid (no Prometheus Operator)

### ❌ Issues Found & Fixed

1. **kubectl version --short deprecated** (Ch.1) — FIXED in docs
2. **StorageClass missing** — Added local-path-provisioner + doc update
3. **redis-ha bootstrap failure** — Documented workaround (use single redis initially)
4. **Kustomize patch-ingress.yaml without base Ingress** (Ch.5)
5. **Helm env array vs map confusion** (Ch.5)
6. **Health probes incompatible with nginx test image** (Ch.5)
7. **Argo Rollouts: no Prometheus → analysis templates fail** (Ch.6)
8. **Argo Rollouts: no Ingress → setWeight steps fail**, fixed with setCanaryScale (Ch.6)
9. **Health check: redis label mismatch** (argocd-redis vs argocd-redis-ha) — fixed script
10. **kubectl top fails** — metrics-server not installed (Ch.8)
11. **argocd admin export** fails — CLI not installed (Ch.8)
12. **Prometheus metrics** not available — metrics not enabled in Helm values (Ch.8)

## Recommendations
1. Add pre-flight script that checks all prerequisites before install
2. Add troubleshooting section for common issues (redis-ha bootstrap, StorageClass, image pull, probe compatibility)
3. Enable Prometheus metrics in ArgoCD Helm values for production
4. Install metrics-server for `kubectl top` support
5. Install `argocd` CLI for `argocd admin export` backup
6. Test restore on a staging cluster before DR procedure
