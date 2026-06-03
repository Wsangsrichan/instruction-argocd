# Prerequisites — การเตรียม Environment

ก่อนติดตั้ง ArgoCD แบบ High Availability จำเป็นต้องเตรียม environment และเครื่องมือต่างๆ ให้พร้อมก่อน หัวข้อนี้ครอบคลุมทุกสิ่งที่ต้องมีก่อนเริ่มต้น

---

## 1. สิ่งที่ต้องเตรียมก่อนติดตั้ง ArgoCD HA

### 1.1 Kubernetes Cluster (v1.30+)

ArgoCD HA ต้องการ Kubernetes cluster เวอร์ชัน 1.30 ขึ้นไป แนะนำให้ใช้ managed Kubernetes service ดังนี้:

- **AWS EKS** — แนะนำใช้ Fargate หรือ Managed Node Group
- **Google GKE** — ใช้ Autopilot หรือ Standard cluster
- **Azure AKS** — ใช้ VMSS หรือ Virtual Nodes
- **On-premises** — Rancher, OpenShift, หรือ kubeadm

> **หมายเหตุ:** สำหรับ production แนะนำ cluster ขนาด **3 nodes ขึ้นไป** เพื่อให้ pods กระจายตัวอยู่คนละ node และรองรับการ failover

### 1.2 kubectl CLI

ติดตั้งและ config `kubectl` ให้เชื่อมต่อกับ cluster ได้ถูกต้อง:

```bash
# ติดตั้ง kubectl (Linux)
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

# ติดตั้ง kubectl (macOS ด้วย Homebrew)
brew install kubectl
```

### 1.3 Helm 3.x

ArgoCD แนะนำให้ติดตั้งด้วย Helm chart เวอร์ชัน 3.x:

```bash
# ติดตั้ง Helm (Linux)
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# ติดตั้ง Helm (macOS)
brew install helm
```

### 1.4 StorageClass

ต้องมี StorageClass ที่รองรับ `ReadWriteOnce` (RWO) อย่างน้อย 1 ประเภท เพื่อใช้สำหรับ Redis PVC ในโหมด HA

- **EKS:** `gp3` (default) หรือ `io1`/`io2`
- **GKE:** `standard` หรือ `standard-rwo`
- **AKS:** `managed-premium`
- **On-prem:** Ceph RBD, Longhorn, OpenEBS, NFS CSI, **local-path-provisioner** (recommended for homelab/small clusters)

> **⚠️ สำคัญ:** StorageClass เป็นสิ่งจำเป็น (REQUIRED) สำหรับ redis-ha ถ้า cluster ไม่มี StorageClass ที่รองรับ dynamic provisioning, redis-ha pods จะไม่สามารถสร้าง PVC ได้และจะ pending ถาวร

### 1.5 DNS Records (สำหรับ Ingress)

ถ้าจะเปิด ArgoCD ผ่าน Ingress ต้องเตรียม DNS record ชี้ไปยัง LoadBalancer:

| Record | Type | Value |
|--------|------|-------|
| `argocd.example.com` | A / CNAME | LoadBalancer IP หรือ hostname |

### 1.6 ข้อกำหนดขั้นต่ำของ Cluster

- **3 nodes** ขั้นต่ำ เพื่อรองรับ HA replicas
- แต่ละ node ควรมี **CPU 2 cores** และ **Memory 4 GiB** ขึ้นไป
- Network policies ต้องอนุญาต traffic ระหว่าง pods ใน namespace `argocd`

---

## 2. คำสั่งตรวจสอบ Environment

รันคำสั่งเหล่านี้เพื่อยืนยันว่า environment พร้อมสำหรับการติดตั้ง:

```bash
# ตรวจสอบ Kubernetes version
kubectl version

# ตรวจสอบ nodes
kubectl get nodes -o wide

# ตรวจสอบ Helm version
helm version --short

# ตรวจสอบ StorageClass
kubectl get storageclass
```

**ตัวอย่างผลลัพธ์ที่คาดหวัง:**

```
$ kubectl version
Client Version: v1.30.0
Kustomize Version: v5.0.4-0.20230601165947-6ce0bf390ce3
Server Version: v1.30.0-eks-xxxxxxx

$ kubectl get nodes -o wide
NAME               STATUS   ROLES    AGE   VERSION   INTERNAL-IP      EXTERNAL-IP
node-1             Ready    <none>   30d   v1.30.0   10.0.1.100       <none>
node-2             Ready    <none>   30d   v1.30.0   10.0.2.100       <none>
node-3             Ready    <none>   30d   v1.30.0   10.0.3.100       <none>

$ helm version --short
v3.14.0+g0659b55

$ kubectl get storageclass
NAME                 PROVISIONER            RECLAIMPOLICY
gp3 (default)        ebs.csi.aws.com       Delete
```

### ตรวจสอบเพิ่มเติม (ไม่บังคับ แต่แนะนำ)

```bash
# ตรวจสอบว่า cluster มี sufficient resources
kubectl top nodes

# ตรวจสอบ CNI plugin (ต้องรองรับ NetworkPolicy)
kubectl get pods -n kube-system -l k8s-app=kube-dns

# ตรวจสอบ ingress controller (ถ้าจะใช้ Ingress)
kubectl get pods -n ingress-nginx
# หรือ
kubectl get svc -n ingress-nginx
```

---

## 3. Architecture Diagram — ArgoCD HA Overview

```
┌─────────────────────────────────────────────────────┐
│                   Kubernetes Cluster                 │
│                                                      │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐ │
│  │ argocd-     │  │ argocd-     │  │ argocd-     │ │
│  │ server-0    │  │ server-1    │  │ server-2    │ │
│  └──────┬──────┘  └──────┬──────┘  └──────┬──────┘ │
│         │                │                │         │
│  ┌──────┴──────┐  ┌─────┴───────┐  ┌─────┴───────┐│
│  │ repo-server │  │ repo-server │  │ repo-server ││
│  │    -0       │  │    -1       │  │    -2       ││
│  └──────┬──────┘  └─────┬───────┘  └─────┬───────┘│
│         │                │                │         │
│  ┌──────┴────────────────┴────────────────┴──┐     │
│  │         application-controller             │     │
│  │     (HA — leader election active)          │     │
│  └───────────────────┬───────────────────────┘     │
│                      │                              │
│  ┌───────────────────┴───────────────────────┐     │
│  │         Redis HA (Sentinel)                │     │
│  │   redis-0   redis-1   redis-2             │     │
│  │   sentinel  sentinel  sentinel            │     │
│  └───────────────────────────────────────────┘     │
└─────────────────────────────────────────────────────┘
         │
         │  Git Repository (GitOps Source)
         ▼
  ┌───────────────┐
  │  Git Repo     │
  │  (manifests)  │
  └───────────────┘
```

### อธิบาย Components

| Component | บทบาท |
|-----------|-------|
| **argocd-server** | API server + Web UI ให้ผู้ใช้เข้าถึง ArgoCD ผ่าน browser |
| **repo-server** | โคลน Git repo และ generate manifests จาก Helm/Kustomize |
| **application-controller** | ตรวจสอบสถานะ cluster และ sync resources กับ desired state |
| **Redis HA** | Cache และ message broker สำหรับ controller communication |

---

## 4. Resource Requirements ขั้นต่ำ

ตารางนี้แสดง resource ขั้นต่ำสำหรับแต่ละ component ในโหมด HA (3 replicas):

| Component | Replicas | CPU Request | Memory Request |
|-----------|----------|-------------|----------------|
| argocd-server | 3 | 100m | 128Mi |
| argocd-repo-server | 3 | 100m | 256Mi |
| argocd-application-controller | 3 | 250m | 512Mi |
| redis | 3 | 100m | 128Mi |

### รวมทั้งหมด (Total Requests)

| Resource | ค่ารวม |
|----------|--------|
| **CPU** | 1,650m (1.65 cores) |
| **Memory** | 3,072Mi (~3 GiB) |

> **แนะนำสำหรับ Production:** ตั้งค่าทั้ง `requests` และ `limits` เพื่อป้องกัน resource starvation ดังนี้:

```yaml
# ตัวอย่าง resource limits สำหรับ production
resources:
  requests:
    cpu: 250m
    memory: 256Mi
  limits:
    cpu: "1"
    memory: 512Mi
```

### Node Size Recommendation

| สถานการณ์ | Node Size | Nodes |
|-----------|-----------|-------|
| Development / Testing | 2 CPU, 4 GiB | 2 |
| Staging | 4 CPU, 8 GiB | 3 |
| Production | 4 CPU, 16 GiB | 3+ |

---

## 5. Pre-flight Checklist

ก่อนดำเนินการติดตั้ง ให้ตรวจสอบรายการนี้ให้ครบ:

- [ ] Kubernetes cluster v1.30+ พร้อมใช้งาน
- [ ] `kubectl` เชื่อมต่อ cluster ได้ถูกต้อง
- [ ] Helm 3.x ติดตั้งแล้ว
- [ ] StorageClass พร้อมใช้งาน (รองรับ RWO)
- [ ] Cluster มี nodes อย่างน้อย 3 nodes
- [ ] แต่ละ node มี resource เหลือพอสำหรับ ArgoCD components
- [ ] DNS record พร้อม (ถ้าใช้ Ingress)
- [ ] Ingress controller ติดตั้งแล้ว (ถ้าใช้ Ingress)

เมื่อ checklist ครบทุกข้อ ก็พร้อมที่จะไปต่อไปยังขั้นตอน [ติดตั้ง ArgoCD HA ด้วย Helm](./02-install-ha.md)

---

🤖 สร้างโดย marine-ai → instruction-argocd
