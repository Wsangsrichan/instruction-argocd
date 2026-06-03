#!/bin/bash
# ============================================================
# argocd-health-check.sh — ArgoCD Health Status Dashboard
# Run: ./argocd-health-check.sh
# ============================================================

echo "╔══════════════════════════════════════════════╗"
echo "║   🐠 ArgoCD Health Check — Marine Ecosystem  ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

# Pod Status
echo "📊 === Pod Status ==="
kubectl get pods -n argocd -o wide 2>/dev/null || echo "  ❌ Cannot connect to cluster"
echo ""

# Pod counts by component
echo "📊 === Component Replicas ==="
for comp in server repo-server application-controller redis; do
  COUNT=$(kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-$comp --no-headers 2>/dev/null | grep -c Running || echo "0")
  echo "  $comp: $COUNT Running"
done
echo ""

# App Sync Status
echo "📊 === Application Sync Status ==="
kubectl get applications.argoproj.io --all-namespaces -o custom-columns=NAME:.metadata.name,NAMESPACE:.metadata.namespace,SYNC:.status.sync.status,HEALTH:.status.health.status 2>/dev/null || echo "  No applications or argocd CLI not available"
echo ""

# Degraded Apps
echo "📊 === Degraded / Out of Sync Apps ==="
DEGRADED=$(kubectl get applications.argoproj.io --all-namespaces -o jsonpath='{range .items[?(@.status.health.status=="Degraded")]}{.metadata.name}{"\n"}{end}' 2>/dev/null)
OUTOFSYNC=$(kubectl get applications.argoproj.io --all-namespaces -o jsonpath='{range .items[?(@.status.sync.status=="OutOfSync")]}{.metadata.name}{"\n"}{end}' 2>/dev/null)

if [ -z "$DEGRADED" ] && [ -z "$OUTOFSYNC" ]; then
  echo "  ✅ All healthy and in sync"
else
  [ -n "$DEGRADED" ] && echo "  🔴 Degraded: $DEGRADED"
  [ -n "$OUTOFSYNC" ] && echo "  🟡 Out of Sync: $OUTOFSYNC"
fi
echo ""

# Redis Status
echo "📊 === Redis Status ==="
REDIS_POD=$(kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-redis --no-headers -o name 2>/dev/null | head -1)
if [ -n "$REDIS_POD" ]; then
  PONG=$(kubectl exec -n argocd "$REDIS_POD" -- redis-cli ping 2>/dev/null || echo "FAIL")
  echo "  Redis ping: $PONG"
else
  echo "  ⚠ No Redis pods found"
fi
echo ""

# Resource Usage
echo "📊 === Resource Usage ==="
kubectl top pods -n argocd 2>/dev/null || echo "  ⚠ metrics-server not available"
echo ""

# Storage
echo "📊 === Persistent Volumes ==="
kubectl get pvc -n argocd 2>/dev/null || echo "  No PVCs"
echo ""

# Leader Election
echo "📊 === Controller Leader ==="
LEADER=$(kubectl get lease -n argocd argocd-application-controller-leader-election -o jsonpath='{.spec.holderIdentity}' 2>/dev/null || \
         kubectl get configmap -n argocd argocd-application-controller-leader-election -o jsonpath='{.metadata.annotations.control-plane\.alpha\.kubernetes\.io/leader}' 2>/dev/null || \
         echo "N/A (StatefulSet, no lease)")
echo "  Leader: $LEADER"
echo ""

echo "╔══════════════════════════════════════════════╗"
echo "║   ✅ Health check complete                   ║"
echo "╚══════════════════════════════════════════════╝"
