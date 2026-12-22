# VPS 自建代理节点全链路架构指南与 GCP 流量熔断守护

> 系统梳理现代自建代理的底层流量架构：**直连（灰云 Reality / AnyTLS / Hy2）vs Cloudflare CDN（橙云优选 WS）vs 家宽住宅 IP 落地链路**，并附赠 **GCP 永久免费机（200 GiB/月 Standard 阶梯）防超额自动流量熔断守护脚本**。

[![sing-box](https://img.shields.io/badge/Core-sing--box-blue)](https://github.com/SagerNet/sing-box)
[![Cloudflare](https://img.shields.io/badge/CDN-Cloudflare%20WS-orange)](#)
[![GCP Free Tier](https://img.shields.io/badge/GCP-195GiB%20Guard-green)](#4-gcp-永久免费机-195-gib-流量熔断守护)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 目录

1. [全链路流量架构图（灰云直连 vs 橙云 CDN vs 家宽落地）](#1-全链路流量架构图灰云直连-vs-橙云-cdn-vs-家宽落地)
2. [主流协议选型对比：Reality / AnyTLS / Hysteria2 / CF-WS](#2-主流协议选型对比reality--anytls--hysteria2--cf-ws)
3. [住宅家宽 IP 落地架构与管理面板选型（dun vs 3x-ui）](#3-住宅家宽-ip-落地架构与管理面板选型dun-vs-3x-ui)
4. [GCP 永久免费机 195 GiB 流量熔断守护](#4-gcp-永久免费机-195-gib-流量熔断守护)
5. [VPS 节点安全与纯洁度自检清单](#5-vps-节点安全与纯洁度自检清单)

---

## 1. 全链路流量架构图（灰云直连 vs 橙云 CDN vs 家宽落地）

理解自建代理最核心的一点，是分清 **“灰云（直连）”**、**“橙云（Cloudflare 代理回源）”** 和 **“前置落地（链式住宅 IP）”** 三条完全不同的网络路径：

```mermaid
flowchart LR
    Local["家庭终端 / 旁路由<br/>(HomeProxy / OpenClash)"]

    subgraph P1["路径 A：灰云直连 (Reality / AnyTLS / Hy2)"]
      direction LR
      VPS1["海外 VPS 公网 IP<br/>(sing-box / BBR)"] --> TARGET1["目标网站 (Google / GitHub / YT)"]
    end

    subgraph P2["路径 B：橙云中转 (Cloudflare CDN + WS)"]
      direction LR
      CF["Cloudflare 边缘机房<br/>(优选 IP / Anycast)"] --> VPS2["海外 VPS 源站<br/>(隐藏真实源 IP)"] --> TARGET2["目标网站"]
    end

    subgraph P3["路径 C：机房中转 + 住宅家宽落地 (防 AI 风控)"]
      direction LR
      VPS3["高速线路 VPS (入口)"] -- "加密隧道 / Detour" --> RES["住宅家宽出口<br/>(纯净原生 ISP IP)"] --> TARGET3["高风控 AI / 金融站点"]
    end

    Local -- "延迟最低 / 速度最快" --> VPS1
    Local -- "保底救命 / 抗 IP 封锁" --> CF
    Local -- "纯洁度最高" --> VPS3
```

### 核心区别速查
- **灰云（DNS Only）**：域名只做解析，流量从本地直奔 VPS 真实 IP。**优点**：少一跳延迟低、跑满带宽；**缺点**：依赖 VPS 线路质量。
- **橙云（Proxied / CF-WS）**：流量先打到最近的 Cloudflare 边缘机房（可替换成延迟更低的“优选 IP”），再由 CF 骨干网回源到你的 VPS。**优点**：即使 VPS 真实 IP 被阻断也能拉通、自带套盾隐藏源站；**缺点**：经过 CF 边缘机房中转，单线程峰值和延迟波动取决于晚高峰 CF 负载。
- **住宅家宽落地**：由于普通机房 ASN（如 Vultr/DO/GCP）容易触发部分高风控站点验证，可在高速 VPS 之后通过 `sing-box` `detour` 或 `Tailscale Exit Node` 串接一跳**海外住宅家宽出口**，兼顾高速中转与极高 IP 纯洁度。

---

## 2. 主流协议选型对比：Reality / AnyTLS / Hysteria2 / CF-WS

| 协议 | 传输层 | 特点与适用场景 | 建议定位 |
| :--- | :---: | :--- | :--- |
| **VLESS + Reality** | TCP + TLS 1.3 | 偷取真实大站证书指纹，免自有证书、抗探测极强、CPU 开销极低 | ⭐ **日常主力首选** |
| **AnyTLS** | TCP + TLS | 新一代填充抗特征协议，解决传统 TLS-in-TLS 流量特征问题 | 主力备选 |
| **Hysteria2 (Hy2)** | UDP (QUIC) | 暴力发包抗丢包，适合高丢包跨国线路（需客户端内核支持最新混淆） | 弱网/晚高峰备用 |
| **VLESS + WS + TLS** | TCP (走 CF CDN) | 配合 Cloudflare 橙云与优选 IP，IP 被封也能救活 | 兜底保命协议 |

---

## 3. 住宅家宽 IP 落地架构与管理面板选型（dun vs 3x-ui）

- **轻量命令行方案（如 `sing-box` 自动化脚本 / `byJoey/dun` 等）**：
  - 零 Web 面板常驻、内存占用极低（适合 1C1G 小鸡如 GCP `e2-micro`），支持一键生成多协议订阅、WARP 局部出站分流与自动同步临时公网 IP。
- **可视化 Web 面板方案（如 `3x-ui`）**：
  - 提供完整网页管理台、多用户流量配额统计、到期时间管理，适合多用户共享或偏好图形界面管理。
  - 若使用面板，务必**关闭公网裸奔端口**（仅监听 `127.0.0.1` + SSH 隧道或反代 + 强密码 + 2FA）。

---

## 4. GCP 永久免费机 195 GiB 流量熔断守护

Google Cloud 永久免费机型 `e2-micro`（美西 `us-west1` / `us-central1` / `us-east1`，30GB 标准磁盘 + **Standard 网络层级每月 200 GiB 免费出站**）非常适合做低成本常驻备用节点，但**一旦超额出站就会产生高额按量流量费**。

本仓库提供经过实战验证的流量熔断守护脚本 [`scripts/gcp-egress-guard.sh`](scripts/gcp-egress-guard.sh)：
- 基于 `vnstat` 每 5 分钟统计当月出站流量（默认阈值 **`195 GiB`**，留足 5 GiB 缓冲）；
- 一旦触达阈值：自动发送 Webhook 告警（支持可选 HMAC-SHA256 签名）并执行 **`poweroff` 强制停机断流**，从物理上杜绝天价账单！

### 快速部署
```bash
sudo apt-get update && sudo apt-get install -y vnstat jq curl bc
sudo systemctl enable --now vnstat

# 安装脚本并修改顶部配置项（网卡名、阈值、可选 Webhook）
sudo install -m 0755 scripts/gcp-egress-guard.sh /usr/local/sbin/gcp-egress-guard.sh

# 添加每 5 分钟巡检定时任务
echo "*/5 * * * * root /usr/local/sbin/gcp-egress-guard.sh >> /var/log/gcp-egress-guard.log 2>&1" | sudo tee /etc/cron.d/gcp-egress-guard
```

---

## 5. VPS 节点安全与纯洁度自检清单

1. **防火墙最小暴露**：UFW / 云安全组仅放行必要业务端口与 SSH；SSH 强制禁用密码登录，仅保留 `ed25519` 公钥认证。
2. **开启 BBR 拥塞控制**：`net.core.default_qdisc=fq` + `net.ipv4.tcp_congestion_control=bbr`。
3. **关闭回国路由**：在服务端 `sing-box` 规则中拦截目标为私有网段与回环流量，防止代理滥用。
4. **IP 纯洁度评估**：部署完成后检查 Scamalytics / ipapi 欺诈分值与黑名单状态，根据纯净度区分日常节点与高风控业务节点。

---

## License

[MIT License](LICENSE) — 仅用于合法网络运维、云成本治理与技术研究。
