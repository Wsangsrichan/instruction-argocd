# ติดตั้ง ArgoCD HA ด้วย Helm

หัวข้อนี้ครอบคลุมการติดตั้ง ArgoCD แบบ High Availability บน Kubernetes โดยใช้ Helm chart พร้อม configuration สำหรับ production

---

## 1. สร้าง Namespace และเพิ่ม Helm Repo

ขั้นแรกสร้าง namespace สำหรับ ArgoCD และเพิ่ม official Helm repository:

```bash
# สร้าง namespace
kubectl create namespace argocd

# เพิ่ม ArgoCD Helm repository
helm repo add argo https://argoproj.github.io/argo-helm

# Update repository index
helm repo update

# ตรวจสอบว่า chart พร้อมใช้งาน
helm search repo argo/argo-cd --versions | head -5
```

**ตัวอย่างผลลัพธ์:**

```
NAME             CHART VERSION   APP VERSION   DESCRIPTION
argo/argo-cd     9.3.7           v3.2.12       A Helm chart for ArgoCD, a declarative...
argo/argo-cd     9.3.6           v3.2.6        A Helm chart for ArgoCD, a declarative...
argo/argo-cd     9.3.5           v3.2.6        A Helm chart for ArgoCD, a declarative...
```

---

## 2. สร้างไฟล์ values-ha.yaml

สร้างไฟล์ custom values สำหรับ HA configuration ดังนี้:

```bash
# สร้างไฟล์ values-ha.yaml
cat > values-ha.yaml << 'EOF'
# ============================================================
# ArgoCD HA Configuration — values-ha.yaml
# ============================================================

# --- Global HA Mode ---
global:
  image:
    tag: "v3.2.12"

# --- Server (API + UI) ---
server:
  replicas: 3

  # ใช้ StatefulSet เพื่อ stable network identity
  # (ไม่บังคับ แต่แนะนำสำหรับ HA)
  ingress:
    enabled: false
    # ถ้าต้องการเปิด Ingress ให้ uncomment ด้านล่าง:
    # hosts:
    #   - argocd.example.com
    # tls:
    #   - secretName: argocd-server-tls
    #     hosts:
    #       - argocd.example.com

  # Resource requests และ limits สำหรับ production
  resources:
    requests:
      cpu: 100m
      memory: 128Mi
    limits:
      cpu: "1"
      memory: 512Mi

  # Extra args สำหรับ HA
  extraArgs:
    - --insecure

  # Service type สำหรับ access
  service:
    type: LoadBalancer
    # ถ้าใช้ Ingress ให้เปลี่ยนเป็น ClusterIP
    # type: ClusterIP

# --- Repo Server ---
repoServer:
  replicas: 3

  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      cpu: "1"
      memory: 1Gi

  # เพิ่ม autoscaling สำหรับ repo-server (ไม่บังคับ)
  autoscaling:
    enabled: false
    # minReplicas: 3
    # maxReplicas: 10
    # targetCPUUtilizationPercentage: 75

# --- Application Controller ---
controller:
  replicas: 3

  # ใช้ StatefulSet สำหรับ leader election ที่เสถียร
  enableStatefulSet: true

  resources:
    requests:
      cpu: 250m
      memory: 512Mi
    limits:
      cpu: "2"
      memory: 2Gi

  # เพิ่มจำนวน concurrent operations
  args:
    statusProcessors: "20"
    operationProcessors: "10"

# --- Redis HA (Sentinel Mode) ---
redis:
  enabled: false

redis-ha:
  enabled: true

  # Redis Sentinel configuration
  sentinel:
    quorum: 2

  replicas: 3

  resources:
    requests:
      cpu: 100m
      memory: 128Mi
    limits:
      cpu: "1"
      memory: 256Mi

  # Persistent storage สำหรับ Redis
  persistentVolume:
    enabled: true
    size: 1Gi
    # storageClassName: "gp3"  # ระบุ StorageClass ที่ต้องการ

  # Anti-affinity เพื่อให้ Redis pods กระจายตัวคนละ node
  hardAntiAffinity: true
  podAntiAffinityPreset: hard

# --- ApplicationSet Controller ---
applicationSet:
  enabled: true

  replicas: 1
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      cpu: "1"
      memory: 512Mi

# --- Notifications Controller ---
notifications:
  enabled: true

  replicas: 1
  resources:
    requests:
      cpu: 50m
      memory: 64Mi
    limits:
      cpu: "200m"
      memory: 128Mi
EOF
```

### อธิบาย Configuration สำคัญ

| ตัวเลือก | ค่า | คำอธิบาย |
|-----------|-----|-----------|
| `server.replicas: 3` | 3 pods | กระจาย traffic ของ API + UI |
| `repoServer.replicas: 3` | 3 pods | โคลน repo และ generate manifests แบบ parallel |
| `controller.replicas: 3` | 3 pods | Leader election แบบ HA |
| `controller.enableStatefulSet: true` | — | ใช้ StatefulSet แทน Deployment เพื่อ stable identity |
| `redis-ha.enabled: true` | — | เปิด Redis Sentinel mode แทน single Redis |
| `redis-ha.replicas: 3` | 3 pods | Redis master + 2 replicas พร้อม Sentinel |
| `redis-ha.sentinel.quorum: 2` | — | ต้องมี 2 จาก 3 Sentinel เห็นด้วยถึงจะ failover |

---

> **⚠️ ข้อควรระวัง: redis-ha Bootstrap Issue**
>
> บน cluster ที่ยังไม่เคยมี redis-ha/sentinel มาก่อน (fresh cluster) redis-ha pods อาจ fail ระหว่าง bootstrap เนื่องจาก sentinel ต้องการ quorum ก่อนจะ elect master ได้ ซึ่งอาจทำให้ `helm install --wait` timeout
>
> **วิธีแก้ (เลือกอย่างใดอย่างหนึ่ง):**
>
> 1. **ติดตั้งแบบ single redis ก่อน** แล้วค่อยเปลี่ยนเป็น redis-ha ภายหลัง:
>    ```bash
>    helm install argocd argo/argo-cd -n argocd \
>      --set redis-ha.enabled=false \
>      --set redis.enabled=true \
>      --timeout 10m --wait
>    ```
>    หลังจาก ArgoCD ทำงานปกติแล้ว จึง upgrade เป็น redis-ha:
>    ```bash
>    helm upgrade argocd argo/argo-cd -n argocd \
>      -f values-ha.yaml --timeout 10m --wait
>    ```
>
> 2. **ข้าม --wait flag** แล้วรอ sentinel bootstrap เอง (อาจใช้เวลา 3-5 นาที):
>    ```bash
>    helm install argocd argo/argo-cd -n argocd \
>      -f values-ha.yaml --timeout 10m
>    # รอจนกว่า redis-ha pods ทั้งหมดจะ Ready
>    kubectl get pods -n argocd -w
>    ```

---

## 3. ติดตั้ง ArgoCD ด้วย Helm

รันคำสั่งติดตั้งพร้อม custom values:

```bash
helm install argocd argo/argo-cd \
  --namespace argocd \
  -f values-ha.yaml \
  --timeout 10m \
  --wait
```

**คำอธิบาย flags:**

| Flag | คำอธิบาย |
|------|-----------|
| `--namespace argocd` | ติดตั้งใน namespace `argocd` |
| `-f values-ha.yaml` | ใช้ custom values จากไฟล์ |
| `--timeout 10m` | รอสูงสุด 10 นาที |
| `--wait` | รอจนกว่า pods ทั้งหมดจะ ready |

**ตัวอย่างผลลัพธ์ที่คาดหวัง:**

```
NAME: argocd
LAST DEPLOYED: Wed May 21 10:00:00 2026
NAMESPACE: argocd
STATUS: deployed
REVISION: 1
TEST SUITE: None
NOTES:
ArgoCD is installed.

To access the ArgoCD UI, follow these steps:

1. Run `kubectl port-forward svc/argocd-server -n argocd 8080:443`
2. Open a browser and go to `https://localhost:8080`
3. Login with username: `admin` and the password from step 2 below

To get the admin password:
  kubectl -n argocd get secret argocd-initial-admin-secret \
    -o jsonpath="{.data.password}" | base64 -d
```

---

## 4. ตรวจสอบหลังติดตั้ง

หลังจากติดตั้งเสร็จ ให้ตรวจสอบสถานะของ pods และ services:

```bash
# ตรวจสอบ pods ทั้งหมดใน namespace argocd
kubectl get pods -n argocd

# ตรวจสอบ services
kubectl get svc -n argocd

# ตรวจสอบ PVCs (สำหรับ Redis HA)
kubectl get pvc -n argocd
```

**ตัวอย่างผลลัพธ์ที่คาดหวัง (pods):**

```
NAME                                                READY   STATUS    RESTARTS   AGE
argocd-application-controller-0                     1/1     Running   0          2m
argocd-application-controller-1                     1/1     Running   0          2m
argocd-application-controller-2                     1/1     Running   0          2m
argocd-applicationset-controller-78f9c6b7d4-abcde   1/1     Running   0          2m
argocd-dex-server-6c8b9b7c5d-fghij                  1/1     Running   0          2m
argocd-notifications-controller-5d6f7g8h9i-jklmn    1/1     Running   0          2m
argocd-redis-ha-0                                   2/2     Running   0          2m
argocd-redis-ha-1                                   2/2     Running   0          2m
argocd-redis-ha-2                                   2/2     Running   0          2m
argocd-repo-server-6b7c8d9e0f-ghijk                 1/1     Running   0          2m
argocd-repo-server-6b7c8d9e0f-lmnop                 1/1     Running   0          2m
argocd-repo-server-6b7c8d9e0f-qrstu                 1/1     Running   0          2m
argocd-server-7a8b9c0d1e-fghij                      1/1     Running   0          2m
argocd-server-7a8b9c0d1e-klmno                      1/1     Running   0          2m
argocd-server-7a8b9c0d1e-pqrst                      1/1     Running   0          2m
```

**ตัวอย่างผลลัพธ์ที่คาดหวัง (services):**

```
NAME                                      TYPE           CLUSTER-IP       EXTERNAL-IP     PORT(S)                      AGE
argocd-applicationset-controller          ClusterIP      10.100.200.1     <none>          7000/TCP,8080/TCP            2m
argocd-dex-server                         ClusterIP      10.100.200.2     <none>          5556/TCP,5557/TCP            2m
argocd-metrics                            ClusterIP      10.100.200.3     <none>          8082/TCP                     2m
argocd-notifications-controller-metrics   ClusterIP      10.100.200.4     <none>          9001/TCP                     2m
argocd-redis-ha                           ClusterIP      10.100.200.5     <none>          6379/TCP                     2m
argocd-redis-ha-announce-0                ClusterIP      10.100.200.6     <none>          26379/TCP,6379/TCP            2m
argocd-redis-ha-announce-1                ClusterIP      10.100.200.7     <none>          26379/TCP,6379/TCP            2m
argocd-redis-ha-announce-2                ClusterIP      10.100.200.8     <none>          26379/TCP,6379/TCP            2m
argocd-repo-server                        ClusterIP      10.100.200.9     <none>          8081/TCP                     2m
argocd-server                            LoadBalancer   10.100.200.10    10.0.1.50       80:31234/TCP,443:31567/TCP    2m
```

---

## 5. ดึง Initial Admin Password

หลังติดตั้งครั้งแรก ArgoCD จะสร้าง admin password แบบ auto-generated เก็บไว้ใน Secret:

```bash
# ดึง admin password
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d && echo
```

> **คำเตือน:** แนะนำให้เปลี่ยนรหัสผ่านทันทีหลังเข้าสู่ระบบครั้งแรก หรือตั้งค่า SSO เพื่อ authentication

เปลี่ยนรหัสผ่านผ่าน CLI:

```bash
# เปลี่ยนรหัสผ่าน admin
kubectl -n argocd exec -it deployment/argocd-server -- \
  argocd passwd admin
```

หรือตั้งค่าผ่าน Helm values ก่อนติดตั้ง:

```yaml
# เพิ่มใน values-ha.yaml
server:
  extraArgs:
    - --insecure
  config:
    accounts.admin.password: "m5cVY2rEuG5Nv4p2"   # bcrypt hash
    accounts.admin.passwordMtime: "2026-01-01T00:00:00Z"
```

---

## 6. ตรวจสอบ HA Status

### 6.1 ตรวจสอบ Replicas ทั้งหมด

```bash
# ตรวจสอบว่า replicas ครบตามที่กำหนด
echo "=== Server replicas ==="
kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-server --no-headers | wc -l

echo "=== Repo-server replicas ==="
kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-repo-server --no-headers | wc -l

echo "=== Controller replicas ==="
kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-application-controller --no-headers | wc -l

echo "=== Redis HA replicas ==="
kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-redis-ha --no-headers | wc -l
```

### 6.2 ตรวจสอบ Redis Sentinel Status

```bash
# ตรวจสอบ Redis master info
kubectl exec -n argocd argocd-redis-ha-0 -- redis-cli -p 6379 info replication

# ตรวจสอบ Sentinel status
kubectl exec -n argocd argocd-redis-ha-0 -- redis-cli -p 26379 sentinel master mymaster
```

**ตัวอย่างผลลัพธ์ (replication info):**

```
# Replication
role:master
connected_slaves:2
slave0:ip=10.100.1.5,port=6379,state=online,offset=142,lag=0
slave1:ip=10.100.2.5,port=6379,state=online,offset=142,lag=0
master_replid:3a4b5c6d7e8f9g0h
master_replid2:0000000000000000
```

### 6.3 ตรวจสอบ Leader Election ของ Controller

```bash
# ตรวจสอบว่า controller ไหนเป็น leader
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-application-controller \
  --tail=20 | grep "become leader"
```

**ตัวอย่างผลลัพธ์:**

```
argocd-application-controller-0 | level=info msg="becoming leader" lease=argocd-application-controller-leader-election
```

หรือตรวจสอบผ่าน Lease resource:

```bash
# ตรวจสอบ Lease resource
kubectl get lease -n argocd argocd-application-controller-leader-election \
  -o jsonpath='{.spec.holderIdentity}' && echo
```

### 6.4 ตรวจสอบ Pod Distribution ข้าม Nodes

```bash
# ตรวจสอบว่า pods กระจายตัวอยู่คนละ node
kubectl get pods -n argocd -o wide --no-headers | awk '{print $1, $NF}' | sort -k2
```

---

## 7. Port-forward เพื่อเข้า UI

### 7.1 ใช้ Port-forward (สำหรับ development)

```bash
# Port-forward ไปยัง ArgoCD server
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

หลังจากรันคำสั่งด้านบน เปิด browser ไปที่: **https://localhost:8080**

> หมายเหตุ: ใช้ `https` ไม่ใช่ `http` เพราะ ArgoCD server ใช้ TLS เป็น default

### 7.2 ใช้ LoadBalancer (สำหรับ production)

ถ้าตั้งค่า `server.service.type: LoadBalancer` ใน values:

```bash
# ดึง external IP ของ ArgoCD server
kubectl get svc argocd-server -n argocd \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' && echo
# หรือ
kubectl get svc argocd-server -n argocd \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}' && echo
```

### 7.3 Login ครั้งแรก

1. เปิด URL ที่ได้ใน browser
2. ยอมรับ self-signed certificate (ถ้ามีคำเตือน)
3. Login ด้วย:
   - **Username:** `admin`
   - **Password:** รหัสที่ได้จาก [ขั้นตอนที่ 5](#5-ดึง-initial-admin-password)

---

## 8. หมายเหตุและเคล็ดลับ

### 8.1 ลด Replicas สำหรับ Cluster เล็ก

ถ้า cluster มี nodes ไม่เพียงพอ สามารถลด replicas เหลือ 2 ได้:

```yaml
# values-ha-small.yaml — สำหรับ cluster เล็ก
server:
  replicas: 2

repoServer:
  replicas: 2

controller:
  replicas: 2
  enableStatefulSet: true

redis-ha:
  enabled: true
  replicas: 3    # Redis ยังคงต้อง 3 replicas เพื่อ quorum
  sentinel:
    quorum: 2
```

### 8.2 ใช้ Dedicated Node Pool

สำหรับ production แนะนำให้ใช้ dedicated node pool สำหรับ ArgoCD เพื่อป้องกัน interference จาก workload อื่น:

```bash
# ตัวอย่าง: เพิ่ม nodeSelector และ tolerations ใน values-ha.yaml
cat >> values-ha.yaml << 'EOF'

# --- Dedicated Node Pool ---
server:
  nodeSelector:
    nodepool: argocd
  tolerations:
    - key: "dedicated"
      operator: "Equal"
      value: "argocd"
      effect: "NoSchedule"

repoServer:
  nodeSelector:
    nodepool: argocd
  tolerations:
    - key: "dedicated"
      operator: "Equal"
      value: "argocd"
      effect: "NoSchedule"

controller:
  nodeSelector:
    nodepool: argocd
  tolerations:
    - key: "dedicated"
      operator: "Equal"
      value: "argocd"
      effect: "NoSchedule"
EOF
```

### 8.3 ตั้งค่า Resource Requests + Limits

สำหรับ production ควรตั้งค่าทั้ง `requests` และ `limits` เพื่อป้องกันปัญหา:

- **ไม่มี limits:** Pod อาจกิน resource มากเกินไปจนกระทบ workload อื่น
- **ไม่มี requests:** Pod อาจถูก evict เมื่อ node ขาด resource

```yaml
# ตัวอย่าง resource settings สำหรับ production
controller:
  resources:
    requests:
      cpu: 500m
      memory: 1Gi
    limits:
      cpu: "2"
      memory: 2Gi

repoServer:
  resources:
    requests:
      cpu: 250m
      memory: 512Mi
    limits:
      cpu: "2"
      memory: 2Gi

server:
  resources:
    requests:
      cpu: 200m
      memory: 256Mi
    limits:
      cpu: "1"
      memory: 512Mi
```

### 8.4 อัปเกรด ArgoCD

เมื่อต้องการอัปเกรดเวอร์ชันใหม่:

```bash
# Update Helm repo
helm repo update

# ตรวจสอบเวอร์ชันล่าสุด
helm search repo argo/argo-cd --versions | head -3

# อัปเกรด (dry-run ก่อน)
helm upgrade argocd argo/argo-cd \
  --namespace argocd \
  -f values-ha.yaml \
  --timeout 10m \
  --wait \
  --dry-run

# อัปเกรดจริง
helm upgrade argocd argo/argo-cd \
  --namespace argocd \
  -f values-ha.yaml \
  --timeout 10m \
  --wait
```

### 8.5 Uninstall ArgoCD

หากต้องการถอนการติดตั้ง:

```bash
# ถอนการติดตั้ง ArgoCD
helm uninstall argocd --namespace argocd

# ลบ namespace (ระวัง: จะลบทุกอย่างใน namespace)
kubectl delete namespace argocd

# ลบ CRDs ที่ ArgoCD ติดตั้งไว้ (ถ้าไม่ต้องการใช้แล้ว)
kubectl delete crd applications.argoproj.io
kubectl delete crd appprojects.argoproj.io
kubectl delete crd applicationsets.argoproj.io
kubectl delete crd argocdexports.argoproj.io
```

---

🤖 สร้างโดย marine-ai → instruction-argocd
