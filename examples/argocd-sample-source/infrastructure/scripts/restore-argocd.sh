#!/bin/bash
# ============================================================
# restore-argocd.sh — ArgoCD Restore from Backup
# Usage: ./restore-argocd.sh /backups/argocd/2026-05-21_0200.tar.gz
# ============================================================
set -euo pipefail

BACKUP_FILE="${1:-}"
if [ -z "$BACKUP_FILE" ]; then
  echo "Usage: $0 <backup.tar.gz>"
  echo "Example: $0 /backups/argocd/2026-05-21_0200.tar.gz"
  exit 1
fi

if [ ! -f "$BACKUP_FILE" ]; then
  echo "❌ Backup file not found: $BACKUP_FILE"
  exit 1
fi

RESTORE_DIR="/tmp/argocd-restore-$$"
trap 'rm -rf "$RESTORE_DIR"' EXIT

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

log "📥 Extracting backup..."
mkdir -p "$RESTORE_DIR"
tar -xzf "$BACKUP_FILE" -C "$RESTORE_DIR"
RESTORE_CONTENT=$(ls "$RESTORE_DIR" | head -1)
RESTORE_PATH="$RESTORE_DIR/$RESTORE_CONTENT"

log ""
log "⚠️  WARNING: This will restore ArgoCD from backup."
log "   Cluster: $(kubectl config current-context 2>/dev/null || echo 'unknown')"
log ""
read -p "Proceed with restore? (yes/no): " CONFIRM
if [ "$CONFIRM" != "yes" ]; then
  log "❌ Restore cancelled"
  exit 0
fi

# 1. Restore Sealed Secrets Key (BEFORE deploying apps)
log "🔑 Restoring Sealed Secrets key..."
if [ -f "$RESTORE_PATH/sealed-secrets-key.yaml" ]; then
  kubectl apply -f "$RESTORE_PATH/sealed-secrets-key.yaml"
  kubectl rollout restart deployment sealed-secrets-controller -n kube-system 2>/dev/null || true
  log "  ✅ Sealed Secrets key restored"
else
  log "  ⚠ No Sealed Secrets key in backup"
fi

# 2. Restore ConfigMaps + Secrets
log "📋 Restoring ConfigMaps and Secrets..."
[ -f "$RESTORE_PATH/configmaps.yaml" ] && kubectl apply -f "$RESTORE_PATH/configmaps.yaml"
[ -f "$RESTORE_PATH/secrets.yaml" ] && kubectl apply -f "$RESTORE_PATH/secrets.yaml"
log "  ✅ ConfigMaps/Secrets restored"

# 3. Restore AppProjects
log "📁 Restoring AppProjects..."
[ -f "$RESTORE_PATH/appprojects.yaml" ] && kubectl apply -f "$RESTORE_PATH/appprojects.yaml"
log "  ✅ AppProjects restored"

# 4. Restore Applications
log "🚀 Restoring Applications..."
if [ -f "$RESTORE_PATH/applications.yaml" ]; then
  kubectl apply -f "$RESTORE_PATH/applications.yaml"
  log "  ✅ Applications restored"
else
  log "  ⚠ No applications in backup — restoring from full export..."
  if [ -f "$RESTORE_PATH/full-export.yaml" ] && [ -s "$RESTORE_PATH/full-export.yaml" ]; then
    kubectl apply -f "$RESTORE_PATH/full-export.yaml"
  else
    log "  ⚠ full-export.yaml is empty or missing (argocd CLI not available)"
  fi
fi

# 5. Restore ApplicationSets
[ -f "$RESTORE_PATH/applicationsets.yaml" ] && kubectl apply -f "$RESTORE_PATH/applicationsets.yaml"

log ""
log "✅ Restore complete!"
log ""
log "Next steps:"
log "  1. Check ArgoCD UI: kubectl port-forward svc/argocd-server -n argocd 8080:443"
log "  2. Verify apps syncing: argocd app list"
log "  3. Trigger refresh if needed: argocd app get <app-name> --refresh"
