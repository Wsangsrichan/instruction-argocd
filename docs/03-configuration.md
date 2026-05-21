# ArgoCD HA Configuration — Ingress, TLS, SSO, RBAC

> ตั้งค่า ArgoCD หลังติดตั้ง — ให้พร้อมสำหรับ production

---

## 1. Ingress + TLS

### 1.1 สร้าง TLS Secret

```bash
# สร้าง self-signed certificate (เฉพาะ dev/test) 
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout argocd-tls.key -out argocd-tls.crt \
  -subj "/CN=argocd.ipptt.com"

kubectl create secret tls argocd-tls \
  --key=argocd-tls.key \
  --cert=argocd-tls.crt \
  -n argocd
```

สำหรับ production — ใช้ cert-manager:

```yaml
# cert-manager-argocd.yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: argocd-tls
  namespace: argocd
spec:
  secretName: argocd-tls
  issuerRef:
    name: letsencrypt-prod
    kind: ClusterIssuer
  dnsNames:
    - argocd.ipptt.com
```

### 1.2 สร้าง Ingress

```yaml
# ingress-argocd.yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: argocd-server
  namespace: argocd
  annotations:
    nginx.ingress.kubernetes.io/ssl-redirect: "true"
    nginx.ingress.kubernetes.io/backend-protocol: "HTTPS"
    nginx.ingress.kubernetes.io/force-ssl-redirect: "true"
    cert-manager.io/cluster-issuer: letsencrypt-prod
spec:
  ingressClassName: nginx
  tls:
    - hosts:
        - argocd.ipptt.com
      secretName: argocd-tls
  rules:
    - host: argocd.ipptt.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: argocd-server
                port:
                  number: 443
```

```bash
kubectl apply -f ingress-argocd.yaml
```

### 1.3 ตรวจสอบ Ingress

```bash
kubectl get ingress -n argocd
# ควรเห็น ADDRESS เป็น IP หรือ hostname ของ LoadBalancer

# ทดสอบ
curl -k https://argocd.ipptt.com
```

---

## 2. SSO / OIDC Integration (Dex)

### 2.1 ภาพรวม

ArgoCD ใช้ **Dex** เป็น OIDC provider — รองรับ Google, GitHub, GitLab, Azure AD, Okta, Keycloak และ OIDC ทั่วไป

```
User → Browser → ArgoCD UI → Redirect Dex → Identity Provider (Google/GitHub/etc.)
                                              ↓
                                       Dex ตรวจสอบแล้ว redirect กลับ
                                              ↓
                                       ArgoCD ตรวจสอบ group membership (RBAC)
```

### 2.2 ตั้งค่า Dex ผ่าน Helm values

```yaml
# argocd-values-sso.yaml — เพิ่มใน values.yaml ของ ArgoCD Helm
server:
  extraArgs:
    - --insecure  # Dex callback ใช้ HTTP (เฉพาะ internal)

configs:
  cm:
    url: https://argocd.ipptt.com
    oidc.config: |
      name: Google
      issuer: https://accounts.google.com
      clientID: $GOOGLE_CLIENT_ID
      clientSecret: $GOOGLE_CLIENT_SECRET
      requestedScopes:
        - openid
        - profile
        - email
      requestedIDTokenClaims:
        email:
          essential: true
  
  rbac:
    policy.csv: |
      g, admin@ipptt.com, role:admin
      g, dev@ipptt.com, role:readonly
    policy.default: role:readonly
    scopes: '[groups, email]'
```

📌 **อย่า commit** `clientSecret` ลง Git — ใช้ Sealed Secrets หรือ External Secrets Operator

### 2.3 GitHub OIDC Example

```yaml
configs:
  cm:
    oidc.config: |
      name: GitHub
      issuer: https://token.actions.githubusercontent.com
      clientID: $GITHUB_OAUTH_CLIENT_ID
      clientSecret: $GITHUB_OAUTH_CLIENT_SECRET
      # GitHub organization restriction
      requestedIDTokenClaims:
        repository_owner:
          essential: true
          values:
            - "marine-org"
```

### 2.4 ตรวจสอบ SSO

```bash
# เข้า ArgoCD UI → Login via SSO → Google/GitHub
# Admin: รับสิทธิ์ admin
# Dev: รับสิทธิ์ readonly

# ดูค่า config ปัจจุบัน
kubectl get configmap argocd-cm -n argocd -o yaml
```

---

## 3. RBAC — Role-Based Access Control

### 3.1 Policy Structure

```
p, <subject/role>, <resource>, <action>, <object>, <allow/deny>
g, <user/group>, <role>
```

### 3.2 ตัวอย่าง RBAC Policy

```csv
# argocd-rbac-cm — policy.csv

# Role definitions
p, role:admin, *, *, *, *, allow
p, role:readonly, *, *, */get, allow
p, role:readonly, *, *, */list, allow
p, role:dev, applications, *, dev-*/*, *, allow
p, role:dev, applications, *, prod-*/*, deny

# Group mappings (from OIDC)
g, admin@ipptt.com, role:admin
g, dev-team@ipptt.com, role:dev

# Default: no access
policy.default: role:readonly
```

### 3.3 Project-Level RBAC (ArgoCD Projects)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata:
  name: production
  namespace: argocd
spec:
  description: Production application project
  sourceRepos:
    - https://github.com/marine-org/*
  destinations:
    - namespace: prod-*
      server: https://kubernetes.default.svc
  clusterResourceWhitelist:
    - group: '*'
      kind: '*'
  roles:
    - name: prod-deployer
      description: Can deploy to production
      policies:
        - p, proj:production:prod-deployer, applications, sync, production/*, allow
      groups:
        - admin@ipptt.com
```

---

## 4. Notifications — Alert เมื่อ Deploy

### 4.1 ติดตั้ง ArgoCD Notifications

```bash
# ติดตั้ง ArgoCD Notifications controller
kubectl apply -n argocd -f \
  https://raw.githubusercontent.com/argoproj-labs/argocd-notifications/release-1.0/manifests/install.yaml
```

### 4.2 ตั้งค่า Slack Notification

```yaml
# argocd-notifications-cm.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: argocd-notifications-cm
  namespace: argocd
data:
  service.slack: |
    token: $SLACK_BOT_TOKEN

  template.app-sync-status: |
    message: |
      Application {{.app.metadata.name}} sync status: {{.app.status.sync.status}}
      Health: {{.app.status.health.status}}
      Repo: {{.app.spec.source.repoURL}}
      {{if .app.status.operationState}}
      Operation: {{.app.status.operationState.message}}
      {{end}}

  trigger.on-sync-failed: |
    - when: app.status.operationState.phase in ['Error', 'Failed']
      send: [app-sync-status]
    - when: app.status.health.status == 'Degraded'
      send: [app-sync-status]

  subscriptions: |
    - recipients:
        - slack:argocd-alerts
      triggers:
        - on-sync-failed
        - on-sync-succeeded
```

---

## 5. สรุป — Production Checklist

| ✅ | หัวข้อ | สถานะ |
|----|--------|--------|
| | Ingress + TLS (cert-manager) | |
| | SSO (Dex + OIDC) | |
| | RBAC (role-based access) | |
| | Notifications (Slack/Teams) | |
| | Resource limits ตั้งค่าแล้ว | |
| | HA (3 replicas ทุก component) | |
| | Backup (ดู 08-monitoring-dr) | |

---

> 🤖 สร้างโดย marine-ai → instruction-argocd
