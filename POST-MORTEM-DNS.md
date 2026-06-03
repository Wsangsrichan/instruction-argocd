# Post-Mortem: ArgoCD DNS Resolution Failure (i/o timeout)

> **Date:** 2026-06-03 | **Duration:** ~2 hours | **Severity:** Critical
> **Cluster:** K8s v1.30.3, DigitalOcean, Calico v3.29.1
> **Impact:** ArgoCD unable to sync any applications — all apps showing `Unknown` status

---

## 1. Executive Summary

ArgoCD หยุด sync ทั้งหมดด้วย error `dial udp 10.96.0.10:53: i/o timeout` — ไม่สามารถ resolve DNS ได้ สาเหตุเกิดจาก **3 layers ซ้อนกัน**: CoreDNS loop → Calico VXLAN tunnel → DigitalOcean Cloud Firewall block UDP ทุกชั้นซ้อนกันทำให้ diagnostic ยากมาก เพราะแก้ทีละชั้นก็ยังไม่หาย

## 2. Timeline (all times UTC+7)

| Time | Event |
|------|-------|
| 16:35 | User reports ArgoCD error: `lookup argocd-repo-server: i/o timeout` |
| 16:36 | Discover CoreDNS single replica, recently restarted |
| 16:38 | Scale CoreDNS → 2 replicas — still failing |
| 16:40 | Discover CoreDNS CrashLoopBackOff — **loop detection** |
| 16:42 | Fix CoreDNS ConfigMap: `forward . 8.8.8.8` instead of `/etc/resolv.conf` |
| 16:45 | DNS works from pod on **same node** as CoreDNS, fails from other nodes |
| 16:50 | Calico VXLAN routes configured but TX=784, **RX=0** on all nodes |
| 17:00 | Try `vxlanMode: Always`, `ipipMode: Always`, restart Calico — no change |
| 17:15 | tcpdump confirms VXLAN packets **leave eth1** correctly but **never arrive** at remote node |
| 17:20 | User adds UDP 4789 to DO Firewall — RX still 0 |
| 17:30 | Force-delete all Calico pods → restart → **cross-node ping works!** |
| 17:32 | TCP cross-node works, **UDP still blocked** — DO Firewall only allowed ICMP |
| 17:35 | User adds **UDP All** to DO Firewall |
| 17:36 | 🎉 **DNS cross-node works!** `argocd-repo-server → 10.101.192.197` |
| 17:40 | Restart all ArgoCD pods + hard refresh |
| 17:42 | ✅ **All apps Synced & Healthy** |

## 3. Root Cause Analysis

### Layer 1: CoreDNS Forwarding Loop

**What happened:** CoreDNS ConfigMap มี `forward . /etc/resolv.conf` ซึ่งใน pod จะ resolve ไปที่ `10.96.0.10` (kube-dns service) — วนกลับมาที่ตัวเอง

**Symptoms:** `[FATAL] plugin/loop: Loop detected`, CrashLoopBackOff

**Fix:** แก้ CoreDNS ConfigMap ให้ forward ไป external DNS:
```
forward . 8.8.8.8 1.1.1.1
```

**Why it happened after cluster restart:** CoreDNS deployment ถูก restart หลายครั้งระหว่าง troubleshooting ก่อนหน้านี้ จนไปถึงจุดที่ loop detection trigger

### Layer 2: Calico VXLAN Cross-Node

**What happened:** Pod networking ระหว่าง node ใช้ VXLAN encapsulation (UDP port 4789) แต่ VXLAN packets ถูก drop ระหว่างทาง

**Symptoms:**
- `ip -s link show vxlan.calico`: TX=784 packets, RX=0
- `tcpdump -i eth1 'udp port 4789'`: packets ส่งออกถูกต้อง
- ฝั่งรับ `tcpdump -i vxlan.calico`: 0 packets

**Fix:** เปลี่ยน `vxlanMode: CrossSubnet` → `Always` + force restart all Calico pods:
```bash
kubectl patch ippool default-ipv4-ippool --type merge \
  -p '{"spec":{"vxlanMode":"Always","ipipMode":"Never","natOutgoing":true}}'
kubectl delete pods -n calico-system --all
```

### Layer 3: DigitalOcean Cloud Firewall (THE REAL KILLER 🔥)

**What happened:** DO Cloud Firewall block **UDP** traffic ระหว่าง droplets — VXLAN (UDP 4789) และ DNS (UDP 53) ถูก drop ทั้งหมด ขณะที่ TCP และ ICMP ผ่านปกติ

**Symptoms:**
- ICMP ping cross-node: ✅ 0% loss
- TCP cross-node (nc -z port 53): ✅ Connected
- UDP cross-node (nc -u port 53): ❌ FAIL

**Fix:** เพิ่ม rules ใน DigitalOcean Dashboard → Firewalls:
```
Inbound Rule: UDP | All Ports | Source: All Droplets
```

## 4. Why Was It So Hard to Diagnose?

1. **Multiple overlapping failures:** 3 issues ซ้อนกัน — แก้ทีละชั้น diagnostic tooling ก็ยัง fail เพราะชั้นถัดไปยังพัง
2. **Same-node vs cross-node asymmetry:** DNS ทำงานบน node เดียวกับ CoreDNS แต่ fail จาก node อื่น → misleading ว่า CoreDNS ทำงานปกติ
3. **Protocol-specific firewall:** ICMP ผ่าน แต่ UDP ไม่ผ่าน — `ping` สำเร็จทำให้คิดว่า network OK แต่ DNS (UDP) ยังล้มเหลว
4. **VXLAN RX=0 silent:** ไม่มี error message ชัดเจน — แค่ packets หายไประหว่างทาง
5. **CoreDNS loop self-inflicted:** การ restart CoreDNS ระหว่าง debug ทำให้เกิด loop ซึ่งเป็นปัญหาใหม่ซ้อนทับ

## 5. Lessons Learned

### ✅ What Went Well

| Practice | Why It Helped |
|----------|--------------|
| `tcpdump` on hostNetwork pods | เห็น VXLAN packets จริงบน eth1 — พิสูจน์ว่า encapsulation ถูกต้อง |
| Protocol-specific tests (ICMP/TCP/UDP) | แยกแยะได้ว่า firewall block UDP เท่านั้น |
| `ip -s link show vxlan.calico` | RX=0 คือ definitive evidence ว่า packets ไม่ถึง |
| Same-node control test | แยก network issue ออกจาก CoreDNS issue |

### ❌ What Could Be Better

| Issue | Recommendation |
|-------|---------------|
| No CNI health monitoring | เพิ่ม Calico metric alert — `felix_vxlan_packets_received=0` |
| CoreDNS `/etc/resolv.conf` loop | ใช้ `forward . 8.8.8.8` เป็น default ใน CoreDNS ConfigMap |
| No DO firewall visibility from cluster | ติดตั้ง `digitalocean-cloud-controller-manager` หรือตรวจสอบ firewall rules ก่อน deploy |
| Single CoreDNS replica risk | ใช้ `podAntiAffinity` + min 2 replicas, topology spread |
| ArgoCD repo-server ไม่ restart อัตโนมัติ | ตั้ง `livenessProbe` ที่ตรวจสอบ DNS resolution |

## 6. Action Items

| # | Action | Priority | Owner |
|---|--------|----------|-------|
| 1 | เพิ่ม DO Firewall rule: UDP All Ports → ทุก droplet ใน cluster | 🔴 Done |
| 2 | CoreDNS ConfigMap: `forward . 8.8.8.8` (ป้องกัน loop) | 🔴 Done |
| 3 | Calico IPPool: `vxlanMode: Always` | 🔴 Done |
| 4 | CoreDNS deployment: min 2 replicas + podAntiAffinity | 🟡 Medium |
| 5 | Verify DO Firewall rules after every droplet create/destroy | 🟡 Medium |
| 6 | Add Calico VXLAN monitoring alert (RX=0) | 🟢 Low |
| 7 | Document DO Firewall prerequisites in instruction-argocd Ch.1 | 🟢 Low |
| 8 | Add pre-flight check script: DNS resolution from any node | 🟢 Low |

## 7. Diagnostic Cheat Sheet

สำหรับ debug DNS/VXLAN issue ในอนาคต:

```bash
# 1. DNS same-node (confirm CoreDNS works)
kubectl run dns --image=alpine --rm -it --restart=Never \
  --overrides='{"spec":{"nodeName":"<COREDNS_NODE>"}}' \
  -- nslookup kubernetes.default.svc.cluster.local

# 2. Cross-node ping (test VXLAN tunnel)
kubectl run ping --image=alpine --rm -it --restart=Never \
  --overrides='{"spec":{"nodeName":"<DIFF_NODE>"}}' \
  -- ping <COREDNS_POD_IP>

# 3. VXLAN RX stats (on each node)
kubectl run vx --image=nicolaka/netshoot --rm -it --restart=Never \
  --overrides='{"spec":{"nodeName":"<NODE>","hostNetwork":true}}' \
  -- ip -s link show vxlan.calico | grep -A5 RX

# 4. Protocol-specific test (isolate firewall)
# TCP: nc -zv <IP> 53
# UDP: nc -u <IP> 53
# ICMP: ping <IP>

# 5. VXLAN packet trace
kubectl run tcpdump --image=nicolaka/netshoot --rm -it --restart=Never \
  --overrides='{"spec":{"nodeName":"<NODE>","hostNetwork":true}}' \
  -- tcpdump -i eth1 -n 'udp port 4789'
```

---

> 🤖 สร้างโดย Hermes Agent → post-mortem ของ instruction-argocd validation
