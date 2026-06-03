# Secret Management — Sealed Secrets, External Secrets, Vault

> การจัดการ secrets ใน GitOps — ปลอดภัย ไม่ leak ไม่ plain text ใน Git

---

## 1. ปัญหาของ Secrets ใน GitOps

```
❌ ห้ามทำ:  ใส่ secret ตรงๆ ใน Git
  apiVersion: v1
  kind: Secret
  data:
    password: cGFzc3dvcmQxMjM=   ← base64 ไม่ปลอดภัย! ถอดได้ง่าย

✅ ต้องทำ:   เข้ารหัสด้วย tool ก่อน commit
```

### เปรียบเทียบ Solutions

| Tool | ความซับซ้อน | การใช้งาน | เหมาะกับ |
|------|-----------|-----------|----------|
| **Sealed Secrets** | ⭐ ง่าย | เข้ารหัสฝั่ง client → decrypt ใน cluster | ทีมเล็ก-กลาง, เริ่มต้น |
| **External Secrets Operator** | ⭐⭐ กลาง | ดึงจาก external provider (AWS/GCP/Vault) | ใช้ cloud |
| **HashiCorp Vault** | ⭐⭐⭐ ยาก | Enterprise-grade secret engine | องค์กรใหญ่, compliance |
| **SOPS + Age** | ⭐⭐ กลาง | เข้ารหัสด้วย public key, decrypt ด้วย KMS | GitOps + multi-cluster |

---

## 2. Sealed Secrets (แนะนำสำหรับเริ่มต้น)

### 2.1 ติดตั้ง

```bash
# ติดตั้ง Sealed Secrets controller ใน cluster
helm repo add sealed-secrets https://bitnami-labs.github.io/sealed-secrets
helm install sealed-secrets sealed-secrets/sealed-secrets \
  --namespace kube-system \
  --set fullnameOverride=sealed-secrets-controller

# ติดตั้ง kubeseal CLI (client-side)
KUBESEAL_VERSION='0.27.1'
curl -sL "https://github.com/bitnami-labs/sealed-secrets/releases/download/v${KUBESEAL_VERSION}/kubeseal-${KUBESEAL_VERSION}-linux-amd64.tar.gz" | tar xz
sudo mv kubeseal /usr/local/bin/
```

### 2.2 วิธีใช้

```bash
# Step 1: สร้าง secret ปกติ (แต่เก็บในไฟล์ TEMP)
kubectl create secret generic db-credentials \
  --from-literal=username=admin \
  --from-literal=password=SuperSecret123 \
  --dry-run=client -o yaml > secret.yaml

# Step 2: Seal → เข้ารหัส
kubeseal --format yaml < secret.yaml > sealed-secret.yaml

# Step 3: ลบไฟล์ secret.yaml (อย่า commit!)
rm secret.yaml

# Step 4: Commit เฉพาะ sealed-secret.yaml
git add sealed-secret.yaml
git commit -m "add sealed db credentials"
```

### 2.3 ตัวอย่าง SealedSecret

```yaml
# sealed-secret.yaml — ปลอดภัยที่จะ commit
apiVersion: bitnami.com/v1alpha1
kind: SealedSecret
metadata:
  name: db-credentials
  namespace: prod
spec:
  encryptedData:
    username: AgB4...encrypted_base64...
    password: AgC7...encrypted_base64...
  template:
    metadata:
      name: db-credentials
      namespace: prod
    type: Opaque
```

```bash
# Deploy ไป cluster — controller จะ decrypt อัตโนมัติ
kubectl apply -f sealed-secret.yaml

# ตรวจสอบ secret ถูกสร้าง
kubectl get secret db-credentials -n prod -o yaml
# แสดงค่า plain text (เฉพาะใน cluster เท่านั้นที่ decrypt ได้)
```

### 2.4 Backup Sealed Secrets Key

```bash
# Backup private key (สำคัญมาก — ถ้าหาย = decrypt ไม่ได้)
kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > sealed-secrets-key-backup.yaml

# เก็บ key นี้ไว้ในที่ปลอดภัย (Vault, 1Password, encrypted USB)
```

---

## 3. External Secrets Operator (ESO)

ใช้เมื่อต้องการ sync secrets จาก external provider เช่น AWS Secrets Manager, GCP Secret Manager, Azure Key Vault, HashiCorp Vault

### 3.1 ติดตั้ง

```bash
helm repo add external-secrets https://charts.external-secrets.io
helm install external-secrets external-secrets/external-secrets \
  --namespace external-secrets \
  --create-namespace
```

### 3.2 AWS Secrets Manager Example

```yaml
# SecretStore — ตั้งค่าว่าจะเชื่อมกับ provider อะไร
apiVersion: external-secrets.io/v1beta1
kind: SecretStore
metadata:
  name: aws-secretsmanager
  namespace: prod
spec:
  provider:
    aws:
      service: SecretsManager
      region: ap-southeast-1
      auth:
        jwt:
          serviceAccountRef:
            name: eso-service-account

---
# ExternalSecret — ระบุว่าจะดึง secret ไหน
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: db-credentials
  namespace: prod
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-secretsmanager
    kind: SecretStore
  target:
    name: db-credentials
    creationPolicy: Owner
  data:
    - secretKey: username
      remoteRef:
        key: prod/database
        property: username
    - secretKey: password
      remoteRef:
        key: prod/database
        property: password
```

### 3.3 Vault + Kubernetes Auth

```yaml
apiVersion: external-secrets.io/v1beta1
kind: SecretStore
metadata:
  name: vault-backend
spec:
  provider:
    vault:
      server: https://vault.ipptt.com
      path: secret
      version: v2
      auth:
        kubernetes:
          mountPath: kubernetes
          role: argocd-reader
          serviceAccountRef:
            name: vault-sa
```

---

## 4. SOPS + Age (Lightweight Alternative)

```bash
# ติดตั้ง
brew install sops age  # macOS
# หรือ binary download

# สร้าง age key
age-keygen -o age-key.txt

# เข้ารหัสไฟล์
sops --encrypt --age $(cat age-key.txt | grep public | cut -d' ' -f4) secret.yaml > secret.enc.yaml

# ถอดรหัส (เฉพาะใน CI / ArgoCD)
sops --decrypt secret.enc.yaml | kubectl apply -f -
```

---

## 5. CI/CD Integration — อย่าให้ Secret Leak

```yaml
# .github/workflows/security-scan.yaml
name: Secret Scan
on: [pull_request]

jobs:
  detect-secrets:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Gitleaks scan
        uses: gitleaks/gitleaks-action@v2
        with:
          config-path: .gitleaks.toml
      - name: TruffleHog scan
        run: |
          pip install trufflehog3
          trufflehog3 --no-history .
```

```bash
# Pre-commit hook — ตรวจสอบก่อน commit
# .git/hooks/pre-commit
#!/bin/bash
if git diff --cached | grep -E 'AKIA|sk-[a-zA-Z0-9]{32}|ghp_[a-zA-Z0-9]{36}'; then
  echo "❌ Possible secret detected! Aborting commit."
  exit 1
fi
```

---

## 6. Best Practices

| # | Practice |
|---|----------|
| 1 | **อย่า commit secrets plain text** |
| 2 | **ใช้ Sealed Secrets** สำหรับเริ่มต้น — ง่ายที่สุด |
| 3 | **ใช้ ESO** สำหรับ cloud-native (AWS/GCP/Azure) |
| 4 | **Rotate secrets** — ตั้ง expiration + auto-rotate |
| 5 | **Scan secrets** ใน CI/CD pipeline |
| 6 | **Backup decryption key** — สำคัญมาก |
| 7 | **Audit log** — ใคร access secret เมื่อไหร่ |
| 8 | **Namespace isolation** — secret ใน prod ใช้ใน dev ไม่ได้ |

---

## 9. ⚠️ Troubleshooting & Validation Notes

> ✅ ทดสอบแล้วบน K8s v1.30.3 (2025-06-03)

### Pitfall 1: kubeseal ต้อง install แบบไม่มี sudo

```bash
# ถ้าไม่มี sudo:
mkdir -p ~/.local/bin
cp kubeseal ~/.local/bin/kubeseal
chmod +x ~/.local/bin/kubeseal
export PATH="$HOME/.local/bin:$PATH"
```

### Pitfall 2: SealedSecret scope ต้องตรงกับ namespace

```bash
# ❌ scope ไม่ตรง — controller จะ decrypt ไม่ได้
kubeseal --scope cluster-wide ... | kubectl apply -n hello-marine-prod

# ✅ ใช้ namespace-wide หรือ strict
kubeseal --scope namespace-wide -n hello-marine-prod
```

### Pitfall 3: SealedSecret มี `spec.encryptedData` ครบทุก field

```yaml
# ❌ มีแค่ placeholder — controller decrypt ไม่ได้
encryptedData:
  username: AgB4...REPLACE_WITH_ACTUAL_ENCRYPTED_VALUE...

# ✅ ใช้ค่า encrypted จริงจาก kubeseal
encryptedData:
  username: AgCqfQ4oNXqEN...
  password: AgCCYeTuG1mt7...
```

### Pitfall 4: ExternalSecret ต้องติดตั้ง ESO ก่อน

```bash
# ถ้ายังไม่มี ExternalSecret CRD — ต้องติดตั้งก่อน
helm repo add external-secrets https://charts.external-secrets.io
helm install external-secrets external-secrets/external-secrets -n external-secrets --create-namespace
```

### ทดสอบบน K8s จริง

| Test | Status |
|------|--------|
| Sealed Secrets Controller | ✅ Running (kube-system) |
| kubeseal v0.37.0 | ✅ |
| Create → Seal → Apply → Decrypt | ✅ |
| test-db-creds (admin/MySecurePass123) | ✅ Verified |
| db-credentials (prod-admin/S3cur3Pr0dP@ss) | ✅ Verified |
| ExternalSecret (ESO) | ⚠️ CRD not installed |

> 🤖 สร้างโดย marine-ai → instruction-argocd
