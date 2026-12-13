# 会话记录：从「测 IP 纯净度」到「香港住宅出口」

> 2026-12-11。记录决策过程、实测数据与踩坑，便于复现和交接。

> 公开版说明：文中的真实出口 IP、公司出口 IP、旧代理 IP 已替换为占位符（`<EXIT_IP_A>` 对应 1080/10001，`<EXIT_IP_B>` 对应 1081/10002，`<EXIT_IP_C>` 对应 1082/10003）。

---

## 1. 起点：IP 纯净度怎么测

结论先行：纯净度不是一个分数，而是一组指标。

1. **出口一致性**：多源交叉（ipinfo / ip-api / ip.sb / Cloudflare trace）。本机实测就撞上了：`ip-api` 与 `ip.sb` 看到上海电信 `<COMPANY_EGRESS_IP>`，`ipinfo` 与 Cloudflare 看到阿里云雅加达 `<OLD_PROXY_IP>` —— 说明存在按域名分流的代理规则，HTTPS 部分流量走了代理。
2. **类型**：ASN、`hosting`、PTR。机房特征：云厂商 ASN、`*.amazonaws.com` 类 PTR。
3. **风险分**：Scamalytics（0-100）、IPQS、AbuseIPDB。
4. **黑名单**：Spamhaus、MXToolbox、Firehol/IPsum。
5. **地理一致性**：whois 注册国 vs geo vs ASN，多库交叉；不一致大概率广播 IP。
6. **环境一致性**：时区、语言、DNS、WebRTC。
7. **业务实测**：目标平台注册/登录，唯一有意义的验收。

---

## 2. 从「香港 VPS 挂住宅」到采购

云主机 IP 永远是机房段，只能把住宅出口「接进来」：

```
VPS（入口/调度） → 住宅代理（出口） → 目标站
```

三条路线：买住宅代理 / 自建家宽 + WireGuard / 4G-5G 移动 IP。

本次走路线 1：**Decodo 独享静态住宅（ISP）**，3 个 IP，$3.33/IP/月，不限流量（公平使用），14 天退款。

选 ASN 时的判断（香港静态池只有两家）：

| ASN | 性质 | 结论 |
|---|---|---|
| Lucky Tone（AS55361） | 香港本地固网运营商，有家庭宽带业务 | 选它 |
| Lumen | 美国一级运营商，香港段为企业/数据中心客户 | 放弃 |
| 随机 | 两者混合 | 放弃（可能抽到 Lumen） |

---

## 3. 验货：发现「ISP 代理」的底细

分配到 3 个 IP：`<EXIT_IP_A>`、`<EXIT_IP_B>`、`<EXIT_IP_C>`。

公开数据核查：

| 检查项 | 结果 |
|---|---|
| ip-api / ipinfo | HK，AS55361 Lucky Tone，`hosting=false` |
| Scamalytics | 0 分，`proxy: No`，`Datacenter: Unknown` |
| 外部黑名单 | Firehol / IP2ProxyLite / IPsum / Spamhaus / X4Bnet 全 No |
| PTR | 无 |
| RDAP | 整段 `122.8.0.0/17` 注册人 **Beijing CNISP Technology Co., Ltd.（CN）** |
| ipapi.is | CNISP 名下地址整段标记 datacenter（其托管商 IPv4 排名 #49） |
| BGP | 该段被 AS7018（AT&T）、AS6079（RCN）、AS55361（Lucky Tone）多地宣告 |

**结论：不是真家宽，是「IDC 段 + ISP ASN 包装」的 ISP 代理。**

- Scamalytics 0 分是**行为分**，只说明没干过坏事，不代表住宅
- `Datacenter: Unknown` 不是「确认非机房」，只是没数据
- 适合：采集、比价、广告验证、中等风控后台
- 不适合：银行、支付、高价值账号

另外 `<EXIT_IP_C>` 在 ip-api 里残留 `AS5065 Bunny Communications`（CDN）记录，虽 BGP 现由 Lucky Tone 宣告，仍降级使用。

---

## 4. 服务器勘察（HK VPS）

| 项 | 值 |
|---|---|
| 系统 | Ubuntu 26.04 LTS，kernel 7.0.0-43 |
| 配置 | 2 vCPU / 1.9GB / 39GB（用 16%） |
| 出口 | AS132203 腾讯云香港 |
| 现有服务 | Xray 占 80/443（VLESS + REALITY），nginx Web 回落 |
| 缺什么 | 无 gost / 3proxy / socat |
| sudo | 免密 |

关键约束：不碰 80/443，不新增公网端口。

---

## 5. 服务端落地：gost 三条链路

```bash
# 安装
curl -fsSL -o gost.tgz https://github.com/go-gost/gost/releases/latest/download/gost_*_linux_amd64.tar.gz
tar xzf gost.tgz && sudo install -m755 gost /usr/local/bin/gost

# 凭据（root 600）
# /etc/gost/resi.env
DECODO_USER=...
DECODO_PASS=...
DECODO_HOST=isp.decodo.com
```

实测端口映射（3 轮稳定性测试）：

| 上游端口 | 出口 | 备注 |
|---|---|---|
| 10001 | <EXIT_IP_A> | 稳定 |
| 10002 | <EXIT_IP_B> | 稳定 |
| 10003 | <EXIT_IP_C> | 稳定 |
| 10000 | 随机 | 不要用 |
| 10004/10005 | 与 10001/10002 重复 | 不要用 |

每个 IP 一个 systemd 服务：`gost-resi-1080/1081/1082`，SOCKS5 在 1080-1082，HTTP 在 1160-1162，全部只绑 `127.0.0.1`。

验证（服务器上）：

```bash
for p in 1080 1081 1082; do
  curl -s -x socks5h://127.0.0.1:$p https://ip.decodo.com/json?provider=IPinfo | grep -o '"ip": "[0-9.]*"'
done
# <EXIT_IP_A> / <EXIT_IP_B> / <EXIT_IP_C>
```

---

## 6. 客户端落地：Xray 链式出站（两个坑）

目标：本机新增住宅入口，复用现有 VLESS/REALITY 隧道，不新增公网暴露。

### 坑 1：`proxySettings` 已被移除

Xray 26.11.9 报错：

```
failed to build outbound config with tag resi-15
The feature outbound "proxySettings" has been removed and migrated to
"streamSettings.sockopt.dialerProxy".
```

修正：

```jsonc
{
  "tag": "resi-15",
  "protocol": "socks",
  "settings": { "servers": [{ "address": "127.0.0.1", "port": 1080 }] },
  "streamSettings": { "sockopt": { "dialerProxy": "hk" } }
}
```

### 坑 2：服务器 freedom 默认拦回环

服务器日志：

```
accepted tcp:127.0.0.1:1080 [vless-443 -> direct]
proxy/freedom: target blocked by a finalrule: tcp:127.0.0.1:1080, blackholing connection
```

Xray 26.x 起，freedom 对来自 VLESS 等入站的流量默认阻断私有/保留地址（防 SSRF）。需要在两处放行：

```jsonc
// routing.rules 最前
{ "type": "field", "ip": ["127.0.0.1/32"], "port": "1080-1082", "outboundTag": "direct" }

// direct outbound 的 settings
"finalRules": [
  { "action": "allow", "ip": ["127.0.0.1/32"], "port": "1080-1082" },
  { "action": "block", "ip": ["geoip:private"] },
  { "action": "allow" }
]
```

顺序：先精确放行三个代理端口，再阻断其余私有地址，保留 SSRF 防护。

### 客户端最终接线

| 入口 | 出口 | 用途 |
|---|---|---|
| `127.0.0.1:1085`（SOCKS5） | <EXIT_IP_A> | 爬虫/Playwright |
| `127.0.0.1:7891`（HTTP） | <EXIT_IP_A> | 浏览器/系统代理 |
| 原 1080/7890 | <HK_SERVER_IP>（不变） | 原 Google 分流 |

住宅入口的 UDP 规则设为 `block`：上游只支持 TCP，放行 UDP 会让 QUIC/WebRTC 绕过代理泄漏真实 IP。

验证：

```bash
curl -s -x http://127.0.0.1:7891 https://www.cloudflare.com/cdn-cgi/trace | grep -E "^(ip|loc|colo)="
# ip=<EXIT_IP_A>  colo=HKG  loc=HK
```

---

## 7. 时区/语言：系统层不可行，改浏览器上下文

尝试过系统层：

- `tzutil /g` → `China Standard Time`（UTC+8，与香港同偏移；Windows 无独立香港时区 ID）
- 结论：改系统时区不会让浏览器 JS 报 `Asia/Hong_Kong`，仍会映射到 `Asia/Shanghai`
- 改系统显示语言需要语言包 + 注销，影响整机，放弃

Edge 启动参数测试：

- `--lang=zh-HK` 在全新 profile 下有效（`navigator.language = zh-HK`）
- 已存在的 profile 会锁定为 `zh-CN`，外部改 `Preferences` 会被回写
- `--accept-lang` 带 q 值会让 `navigator.languages` 出现 `"zh;q=0.9"` 这类脏值
- 最终放弃 Edge 方案

采用 Playwright 持久化上下文：

```python
ctx = p.chromium.launch_persistent_context(
    profile_dir, headless=False,
    locale="zh-HK", timezone_id="Asia/Hong_Kong",
    proxy={"server": "http://127.0.0.1:7891"},
    args=["--force-webrtc-ip-handling-policy=disable_non_proxied_udp"],
)
```

实测：

```json
{"lang": "zh-HK", "langs": ["zh-HK"], "tz": "Asia/Hong_Kong"}
```

---

## 8. 最终验证数据

| 链路 | 出口 | ASN | 到 CF HKG 延迟 |
|---|---|---|---|
| 1080 / 1160 | <EXIT_IP_A> | AS55361 | 64ms |
| 1081 / 1161 | <EXIT_IP_B> | AS55361 | 38ms |
| 1082 / 1162 | <EXIT_IP_C> | AS55361 | 34ms |
| 直连 | <HK_SERVER_IP> | AS132203 腾讯云 | — |

Playwright 环境：`zh-HK` + `Asia/Hong_Kong` + 出口 `<EXIT_IP_A>`。

---

## 9. 遗留事项

- [ ] Decodo 密码曾在聊天中出现，应到面板轮换并更新 `/etc/gost/resi.env`
- [ ] 本机 xray 无开机自启（未注册计划任务）
- [ ] 若需从其他设备使用，走 SSH 隧道，勿把 1080 绑到 0.0.0.0
- [ ] 14 天退款窗口内用目标平台实测，决定这 3 个 IP 留还是退
- [ ] <EXIT_IP_C> 仅作低风险用途
