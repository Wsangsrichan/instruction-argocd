# instruction-argocd

> คู่มือติดตั้งและใช้งาน ArgoCD แบบ HA บน Kubernetes — GitOps

## Project Purpose
สร้างคู่มือการติดตั้ง ArgoCD แบบ High Availability (HA) พร้อม use case การทำ GitOps และการ deploy กับ Kubernetes cluster

## Content Requirements

### 1. ติดตั้ง ArgoCD HA
- Prerequisites (kubectl, cluster, storage, ingress)
- ติดตั้ง ArgoCD ด้วย Helm (แนะนำ) หรือ manifests
- ตั้งค่า HA: 3 replicas สำหรับทุก component (server, repo-server, application-controller, redis)
- Redis HA (sentinel mode หรือ external Redis)
- Ingress / LoadBalancer สำหรับ argocd-server
- TLS certificate setup
- SSO integration (OIDC/Dex)

### 2. GitOps Workflow
- GitOps principles
- App of Apps pattern
- Directory structure สำหรับ GitOps repo
- Sync policies (auto-sync, self-heal, pruning)
- Multi-cluster management

### 3. Use Cases
- Deploy application จาก Git ไปยัง K8s cluster
- Multi-environment (dev/staging/prod) ด้วย Kustomize/Helm overlays
- Blue/Green หรือ Canary deployment
- Secret management (Sealed Secrets / External Secrets Operator)
- DR + cluster bootstrapping

### 4. Deploy กับ K8s Cluster
- ตัวอย่าง Application manifests
- ArgoCD Application/ApplicationSet CRDs
- Progressive delivery with Argo Rollouts (optional)
- Monitoring + alerts (Prometheus metrics)

## Tech Stack
- ArgoCD v2.x (latest stable)
- Helm charts
- Kubernetes 1.30+
- Documentation format: Markdown + YAML

## Design
- ภาษาไทยเป็นหลัก, keywords/commands เป็นอังกฤษ
- จัดระเบียบเป็น section ชัดเจน: ติดตั้ง → ตั้งค่า → GitOps → Use Cases
- มี code block สำหรับทุก command และ YAML
- มี diagram แบบ ASCII/text อธิบาย architecture

## Golden Rules
- Never commit secrets
- All YAML examples must be valid
- Commands must be copy-paste ready
- Attribution: 🤖 สร้างโดย marine-ai → instruction-argocd
