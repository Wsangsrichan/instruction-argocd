#!/bin/bash
# ============================================================
# backup-argocd.sh — ArgoCD Full Backup
# Run as daily cron job: 0 2 * * * /path/to/backup-argocd.sh
# ============================================================
set -euo pipefail

BACKUP_ROOT="${BACKUP_ROOT:-/backups/argocd}"
BACKUP_DIR="$BACKUP_ROOT/$(date +%Y-%m-%d_%H%M)"
RETENTION_DAYS=30

mkdir -p "$BACKUP_DIR"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

log "📦 Starting ArgoCD backup to $BACKUP_DIR"

# 1. Backup ConfigMaps + Secrets
log "  → Backing up ConfigMaps..."
kubectl get configmap -n argocd -o yaml > "$BACKUP_DIR/configmaps.yaml" 2>/dev/null || log "  ⚠ ConfigMap backup failed"

log "  → Backing up Secrets..."
kubectl get secret -n argocd -o yaml > "$BACKUP_DIR/secrets.yaml" 2>/dev/null || log "  ⚠ Secret backup failed"

# 2. Backup all Applications
log "  → Backing up Applications..."
kubectl get applications.argoproj.io --all-namespaces -o yaml > "$BACKUP_DIR/applications.yaml" 2>/dev/null || log "  ⚠ Application backup failed"

# 3. Backup AppProjects
log "  → Backing up AppProjects..."
kubectl get appprojects.argoproj.io --all-namespaces -o yaml > "$BACKUP_DIR/appprojects.yaml" 2>/dev/null || log "  ⚠ AppProject backup failed"

# 4. Backup ApplicationSets
log "  → Backing up ApplicationSets..."
kubectl get applicationsets.argoproj.io --all-namespaces -o yaml > "$BACKUP_DIR/applicationsets.yaml" 2>/dev/null || log "  ⚠ ApplicationSet backup failed (may not be installed)"

# 5. Full export via argocd admin
log "  → Running argocd admin export..."
argocd admin export -n argocd > "$BACKUP_DIR/full-export.yaml" 2>/dev/null || log "  ⚠ argocd admin export failed"

# 6. Backup Sealed Secrets Key (CRITICAL!)
log "  → Backing up Sealed Secrets key..."
kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > "$BACKUP_DIR/sealed-secrets-key.yaml" 2>/dev/null || log "  ⚠ Sealed Secrets key backup failed (may not be installed)"

# 7. Create manifest
cat > "$BACKUP_DIR/MANIFEST.txt" << EOF
Backup Date: $(date)
Cluster: $(kubectl config current-context 2>/dev/null || echo "unknown")
Contents:
  - configmaps.yaml       : ArgoCD ConfigMaps
  - secrets.yaml          : ArgoCD Secrets
  - applications.yaml     : All Application CRDs
  - appprojects.yaml      : All AppProject CRDs
  - applicationsets.yaml  : All ApplicationSet CRDs
  - full-export.yaml      : Complete argocd admin export
  - sealed-secrets-key.yaml: Sealed Secrets encryption key
EOF

# 8. Compress
log "  → Compressing..."
tar -czf "$BACKUP_DIR.tar.gz" -C "$(dirname "$BACKUP_DIR")" "$(basename "$BACKUP_DIR")"
rm -rf "$BACKUP_DIR"

# 9. Upload to S3 (optional)
# aws s3 cp "$BACKUP_DIR.tar.gz" "s3://marine-backups/argocd/$(date +%Y/%m/%d)/argocd-backup.tar.gz" --sse AES256

# 10. Cleanup old backups
log "  → Cleaning up backups older than $RETENTION_DAYS days..."
find "$BACKUP_ROOT/" -name "*.tar.gz" -mtime +$RETENTION_DAYS -delete 2>/dev/null || true

SIZE=$(du -h "$BACKUP_DIR.tar.gz" | cut -f1)
log "✅ Backup complete: $BACKUP_DIR.tar.gz ($SIZE)"
