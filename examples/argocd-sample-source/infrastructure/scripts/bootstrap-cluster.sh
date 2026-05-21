#!/bin/bash
# ============================================================
# bootstrap-cluster.sh — Bootstrap K8s cluster from scratch
# Usage: ./bootstrap-cluster.sh <cluster-name>
# ============================================================
set -euo pipefail

CLUSTER_NAME="${1:-}"
if [ -z "$CLUSTER_NAME" ]; then
  echo "Usage: $0 <cluster-name>"
  echo "Example: $0 dev-cluster"
  exit 1
fi

GITOPS_REPO="https://github.com/marine-org/gitops-config.git"
ARGOCD_NAMESPACE="argocd"
HELM_TIMEOUT="10m"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

log "🚀 Bootstrapping cluster: $CLUSTER_NAME"
log "============================================"

# 0. Verify prerequisites
log "0. Verifying prerequisites..."
command -v kubectl >/dev/null 2>&1 || { log "❌ kubectl not found"; exit 1; }
command -v helm >/dev/null 2>&1 || { log "❌ helm not found"; exit 1; }
command -v argocd >/dev/null 2>&1 || { log "⚠ argocd CLI not found — install: brew install argocd"; }

NODES=$(kubectl get nodes --no-headers 2>/dev/null | wc -l)
log "   Cluster has $NODES node(s)"

# 1. Install ArgoCD
log "1. Installing ArgoCD HA..."
kubectl create namespace "$ARGOCD_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

helm repo add argo https://argoproj.github.io/argo-helm 2>/dev/null || true
helm repo update

if [ -f "infrastructure/argocd/values-ha.yaml" ]; then
  VALUES_FILE="infrastructure/argocd/values-ha.yaml"
elif [ -f "../infrastructure/argocd/values-ha.yaml" ]; then
  VALUES_FILE="../infrastructure/argocd/values-ha.yaml"
else
  log "⚠ values-ha.yaml not found — using defaults"
  VALUES_FILE=""
fi

if [ -n "$VALUES_FILE" ]; then
  helm upgrade --install argocd argo/argo-cd     --namespace "$ARGOCD_NAMESPACE"     -f "$VALUES_FILE"     --timeout "$HELM_TIMEOUT"     --wait
else
  helm upgrade --install argocd argo/argo-cd     --namespace "$ARGOCD_NAMESPACE"     --timeout "$HELM_TIMEOUT"     --wait
fi

log "   ✅ ArgoCD installed"

# 2. Wait for ArgoCD to be ready
log "2. Waiting for ArgoCD to be ready..."
kubectl wait --for=condition=available deployment/argocd-server -n "$ARGOCD_NAMESPACE" --timeout=300s

# 3. Get initial admin password
log "3. Getting admin password..."
ARGOCD_PASSWORD=$(kubectl -n "$ARGOCD_NAMESPACE" get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" 2>/dev/null | base64 -d || echo "")

# 4. Login
log "4. Logging in to ArgoCD..."
if [ -n "$ARGOCD_PASSWORD" ]; then
  argocd login --username admin --password "$ARGOCD_PASSWORD" --insecure argocd-server."$ARGOCD_NAMESPACE".svc 2>/dev/null ||   argocd login --username admin --password "$ARGOCD_PASSWORD" --port-forward --port-forward-namespace "$ARGOCD_NAMESPACE" 2>/dev/null ||   log "   ⚠ Could not login via argocd CLI — use kubectl port-forward"
fi

# 5. Deploy root app — App of Apps
log "5. Deploying root app..."
if [ -f "apps/root-app.yaml" ]; then
  kubectl apply -f apps/root-app.yaml
elif [ -f "../apps/root-app.yaml" ]; then
  kubectl apply -f ../apps/root-app.yaml
else
  log "   ⚠ root-app.yaml not found — deploy manually:"
  log "     kubectl apply -f apps/root-app.yaml"
fi

# 6. Apply Ingress (if available)
log "6. Setting up Ingress..."
if [ -f "infrastructure/argocd/ingress-argocd.yaml" ]; then
  kubectl apply -f infrastructure/argocd/ingress-argocd.yaml 2>/dev/null || true
fi

log ""
log "============================================"
log "✅ Cluster '$CLUSTER_NAME' bootstrapped!"
log ""
log "📋 Summary:"
log "   ArgoCD URL: https://argocd.ipptt.com"
log "   Admin password: ${ARGOCD_PASSWORD:-check secret argocd-initial-admin-secret}"
log ""
log "🔜 Next Steps:"
log "   1. Access UI: kubectl port-forward svc/argocd-server -n $ARGOCD_NAMESPACE 8080:443"
log "   2. Change password: argocd account update-password"
log "   3. Configure SSO: kubectl apply -f infrastructure/argocd/argocd-cm-sso.yaml"
log "   4. Watch sync: argocd app list"
