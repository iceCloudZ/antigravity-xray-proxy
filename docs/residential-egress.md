# 住宅出口扩展（Residential Egress）

在本套件「Google 白名单 → 香港直出」的基础上，增加一条**可选的「全流量 → 香港住宅 IP」链式出站**。

- 入口仍是本机 Xray，复用同一条 VLESS + REALITY 隧道
- 出口换成 Decodo 独享静态住宅（ISP）代理，按端口区分出口 IP
- 不新增公网端口，代理只监听 `127.0.0.1`

---

## 1. 前因后果

| 阶段 | 结论 |
|---|---|
| 起点：测 IP 纯净度 | 纯净度 = 类型（住宅/机房）+ 风险分 + 黑名单 + 地理一致性 + 环境一致性，最后用目标业务实测 |
| 选型：香港 VPS 挂住宅 | 云主机 IP 永远是机房段，只能「把住宅出口接进来」：VPS 做入口，住宅代理做出口 |
| 采购：Decodo 静态 ISP | 3 个独享 IP，$3.33/IP/月，不限流量（公平使用），14 天退款 |
| 验货：发现底细 | 三个 IP 的 `/17` 段 whois 注册人是 **Beijing CNISP Technology（北京 IDC）**，ASN 是 `AS55361 Lucky Tone`；ipapi.is 把 CNISP 整段标为 datacenter。**这是 ISP 代理，不是真家宽** |
| 落地：gost 转发 | 香港 VPS 上 gost 监听 `127.0.0.1:1080-1082`，按端口映射到 Decodo 的 `10001-10003` |
| 客户端：Xray 链式 | 本机 Xray 新增 `resi` 出站，经现有 VLESS/REALITY 隧道拨到服务器的 `127.0.0.1:1080` |
| 环境对齐 | Playwright 持久化上下文：`Asia/Hong_Kong` + `zh-HK` + 住宅代理 + 关闭非代理 UDP（WebRTC） |

### 验货数据

| IP | ASN | Scamalytics | 黑名单 | Datacenter | 判断 |
|---|---|---|---|---|---|
| <EXIT_IP_A> | AS55361 Lucky Tone | 0 | 全清 | Unknown | 可用（主力） |
| <EXIT_IP_B> | AS55361 Lucky Tone | 0 | 全清 | Unknown | 可用（主力） |
| <EXIT_IP_C> | AS55361 Lucky Tone | 0 | 全清 | Unknown | 历史上有 AS5065 Bunny CDN 记录，降级使用 |

> `Scamalytics 0 分是行为分，不是住宅证明`。适合采集、比价、广告验证、中等风控后台；不适合银行、支付、高价值账号。

---

## 2. 架构

```
[业务 / 浏览器 / 爬虫]
        │  socks5h 127.0.0.1:<RESI_SOCKS_PORT>   或   http 127.0.0.1:<RESI_HTTP_PORT>
        ▼
[本机 Xray]  ── 出站 resi（socks 127.0.0.1:<RESI_UPSTREAM_PORT> + dialerProxy=proxy）
        │  VLESS + REALITY（现有隧道）
        ▼
[香港 VPS · Xray inbound]
        │  routing: 127.0.0.1:1080-1082 → direct
        │  freedom finalRules: 放行上述回环端口
        ▼
[香港 VPS · gost]  socks5 127.0.0.1:1080/1081/1082（HTTP 1160/1161/1162）
        ▼
[isp.decodo.com:10001 / 10002 / 10003]
        ▼
<EXIT_IP_A> / <EXIT_IP_B> / <EXIT_IP_C>（香港，AS55361）
```

为什么是应用层链式而不是 NAT：住宅代理只给 SOCKS5/HTTP 入口，不是 VPN 对端，无法用 WireGuard 对接。

---

## 3. 服务端（香港 VPS）

### 3.1 gost 三条链路

| systemd 服务 | SOCKS5 | HTTP | 上游 | 出口 IP |
|---|---|---|---|---|
| `gost-resi-1080` | 127.0.0.1:1080 | 127.0.0.1:1160 | isp.decodo.com:10001 | <EXIT_IP_A> |
| `gost-resi-1081` | 127.0.0.1:1081 | 127.0.0.1:1161 | isp.decodo.com:10002 | <EXIT_IP_B> |
| `gost-resi-1082` | 127.0.0.1:1082 | 127.0.0.1:1162 | isp.decodo.com:10003 | <EXIT_IP_C> |

一键部署：

```bash
sudo DECODO_USER=xxx DECODO_PASS=xxx DECODO_HOST=isp.decodo.com \
     LOCAL_PORTS="1080 1081 1082" UPSTREAM_PORTS="10001 10002 10003" \
     bash server/setup-gost.sh
```

- 凭据写入 `/etc/gost/resi.env`（600），systemd `EnvironmentFile` 注入
- 只监听 `127.0.0.1`，不对公网暴露

### 3.2 Xray 放行回环（关键）

Xray 26.x 起，freedom 出站对来自 VLESS 等入站的流量**默认阻断私有/保留地址**（防 SSRF）。链式出站的目标是服务器自己的 `127.0.0.1:1080`，会被拦：

```
proxy/freedom: target blocked by a finalrule: tcp:127.0.0.1:1080
```

按 `server/xray-finalrules.snippet.json` 在两处放行：

```jsonc
// routing.rules 最前面
{ "type": "field", "ip": ["127.0.0.1/32"], "port": "1080-1082", "outboundTag": "direct" }

// direct (freedom) outbound 的 settings
"finalRules": [
  { "action": "allow", "ip": ["127.0.0.1/32"], "port": "1080-1082" },
  { "action": "block", "ip": ["geoip:private"] },
  { "action": "allow" }
]
```

顺序很重要：先精确放行三个代理端口，再阻断其余私有地址，保持 SSRF 防护。

### 3.3 Decodo 端口规律（实测）

- `10001 → .15.32`、`10002 → .86.81`、`10003 → .83.41` 稳定绑定
- `10000` 是随机池，每次可能不同
- `10004/10005` 与 `10001/10002` 重复

---

## 4. 客户端（Windows）

### 方式一：安装器

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<IP>" -VlessUuid "<UUID>" `
  -RealityPublicKey "<PUB>" -RealityShortId "<SHORTID>" `
  -Residential -ResidentialUpstreamPort 1080 `
  -ResidentialSocksPort 1085 -ResidentialHttpPort 7891
```

`.env` 里对应：

```ini
RESIDENTIAL=1
RESIDENTIAL_UPSTREAM_PORT=1080
RESIDENTIAL_SOCKS_PORT=1085
RESIDENTIAL_HTTP_PORT=7891
```

### 方式二：手工（等价改动）

在现有 `config.json` 中增加：

```jsonc
// outbounds
{
  "tag": "resi",
  "protocol": "socks",
  "settings": { "servers": [{ "address": "127.0.0.1", "port": 1080 }] },
  "streamSettings": { "sockopt": { "dialerProxy": "proxy" } }
},
{ "tag": "block", "protocol": "blackhole", "settings": {} }

// inbounds
{ "tag": "resi-in-http",  "listen": "127.0.0.1", "port": 7891, "protocol": "http",  "settings": {} },
{ "tag": "resi-in-socks", "listen": "127.0.0.1", "port": 1085, "protocol": "socks", "settings": { "udp": false } }

// routing.rules 最前面
{ "type": "field", "inboundTag": ["resi-in-http","resi-in-socks"], "network": "tcp", "outboundTag": "resi" },
{ "type": "field", "inboundTag": ["resi-in-http","resi-in-socks"], "network": "udp", "outboundTag": "block" }
```

要点：

- **Xray 26.x 移除了 outbound 的 `proxySettings`**，链式改由 `streamSettings.sockopt.dialerProxy` 实现
- UDP 必须 `block`：住宅上游只支持 TCP，放行会让 QUIC/WebRTC 绕过代理泄漏真实 IP
- 原有 `HTTP_PORT`/`SOCKS_PORT` 行为不变，住宅入口独立端口

#### 变体：让 Google 白名单流量也固定走住宅出口

默认 `-Residential` 下，原 `7890` 上的 Google 白名单流量仍从机房 IP 出，只有 `7891/1085` 走住宅。
如果某台设备的要求是「本机所有 Google 流量固定走某一个住宅 IP，其它流量照旧直连」，加 `-ResidentialGoogle`：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<IP>" -VlessUuid "<UUID>" `
  -RealityPublicKey "<PUB>" -RealityShortId "<SHORTID>" `
  -ResidentialGoogle -ResidentialUpstreamPort 1081
```

它只做一件事：把原 Google 白名单规则的目标出站从 `proxy` 改成 `resi`（模板里的 `{{RESI_GOOGLE_OUTBOUND}}`）。
系统代理仍指向 `HTTP_PORT`，所以 Antigravity、Gemini CLI 无需任何改动。多台设备各用一个出口 IP 时，每台选不同的 `ResidentialUpstreamPort`。
不加这个开关时行为与之前完全一致。

### 方式三：浏览器环境（可选）

`tools/pw_hk.py`：Playwright 持久化上下文，`locale=zh-HK`、`timezone_id=Asia/Hong_Kong`、代理指向住宅入口、关闭非代理 UDP。

```bash
RESI_PROXY=http://127.0.0.1:7891 python tools/pw_hk.py
```

实测：

```json
{"lang": "zh-HK", "langs": ["zh-HK"], "tz": "Asia/Hong_Kong"}
```

> 为什么不在系统层改：Windows 只有 `China Standard Time`（UTC+8，已与香港同偏移，且无独立香港时区 ID），浏览器 JS 仍会报 `Asia/Shanghai`；改系统显示语言需要语言包并注销，影响整机。时区/语言必须在浏览器上下文层覆盖。

---

## 4b. 按设备分配出口（服务端，推荐）

第 4 节是在**客户端**做链式：本机 Xray 先经隧道拨到服务器的回环端口，每个新连接要多 2 个跨海往返，
晚高峰丢包时实测比直出慢 1–2 秒；手机客户端也未必支持链式。

更省事的做法是让**服务端**决定出口：每台设备一个独立的 VLESS 用户（email 为 `<设备名>-resi`），
服务器按用户把流量送到对应的出口。客户端只需要一条普通的 VLESS 出站。

```bash
sudo bash server/setup-device-exits.sh desktop=1081 laptop=1080
sudo bash server/setup-device-exits.sh --dry-run desktop=1081 laptop=1080   # 只校验并预览，不写入
```

> **演练必须用 `--dry-run`。** `sudo` 默认清空环境变量，`DRY_RUN=1 sudo bash ...` 里的 `DRY_RUN` 到不了脚本，
> 会被当成正式执行，直接写入并重启 Xray。`DRY_RUN`、`INBOUND_TAGS`、`XRAY_BIN`、`XRAY_CONFIG` 这些变量也一样，
> 要传进去得写成 `sudo env 名称=值 bash ...`。

脚本做的事：

- 给 `vless-443`（可用 `sudo env INBOUND_TAGS="vless-443 vless-80" bash ...` 扩大范围）加上每个设备的用户；首次生成 UUID，重复执行不更换
- 出站按端口复用：已有指向 `127.0.0.1:<端口>` 的 socks 出站就直接用，否则新建 `resi-<端口>`
- 路由：该用户的 TCP 全部走对应出口；发往 Google 域名的 UDP 丢弃，让客户端回落到 TCP（住宅上游只支持 TCP）
- 其它用户、出站与规则一律不动；写入前先 `xray -test`，起不来自动回滚；备份为 `config.json.bak-device-exits-<时间戳>`

客户端就是普通安装，只把 UUID 换成该设备自己的：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<IP>" -VlessUuid "<该设备的 UUID>" `
  -RealityPublicKey "<PUB>" -RealityShortId "<SHORTID>" `
  -ExpectedEgressIp "<EXIT_IP_B>"
```

验证：`curl -x http://127.0.0.1:7890 https://ipinfo.io/ip` 应返回该设备的出口 IP；服务器日志里该设备不应再出现 `127.0.0.1:108x` 的目标（那是客户端链式才会有的）。

注意：

- UUID 即登录凭据，只写进对应设备的配置，不要提交进仓库
- 原有的共享用户保持原行为（从机房 IP 直出，也可继续用于客户端链式），作为回退保留
- 撤销某台设备：从入站的 `clients` 里删掉它的条目，并删掉引用它的 `user` 规则，`systemctl restart xray`

## 5. 验证

```bash
# 服务器上，逐条验证出口
for p in 1080 1081 1082; do
  curl -s -x socks5h://127.0.0.1:$p https://ip.decodo.com/json?provider=IPinfo \
    | grep -o '"ip": "[0-9.]*"'
done

# 本机
curl -s -x http://127.0.0.1:7891 https://www.cloudflare.com/cdn-cgi/trace | grep -E "^(ip|loc|colo)="
```

实测延迟（到 Cloudflare HKG）：`.15.32` 64ms、`.86.81` 38ms、`.83.41` 34ms。

`tools/verify-egress.sh` 可一次输出出口 IP、ASN、风险分、黑名单。

---

## 6. 运维

| 操作 | 命令 |
|---|---|
| 查看状态 | `systemctl status gost-resi-1080` |
| 看日志 | `journalctl -u gost-resi-1080 -n 50` |
| 切 IP | 改 `config.json` 里 `resi` 的 `port`：1080/1081/1082，重启 xray |
| 换密码 | 改 `/etc/gost/resi.env` 后重启三个服务 |
| 回滚服务端 | 恢复 `config.json.bak-*` + `systemctl restart xray` |
| 回滚本机 | 恢复 `config.json.bak` + 重启 xray |

常见故障：

1. 链式请求超时 → 检查服务器 Xray 日志是否出现 `target blocked by a finalrule`
2. 出口不是预期 IP → 检查 `10001/10002/10003` 映射，别用 10000
3. 浏览器时区不对 → 必须用 Playwright/CDP 覆盖，普通窗口改不了

---

## 7. 安全与合规

- 凭据只存在于 `.env`（本地）与 `/etc/gost/resi.env`（服务器，600），**不入库**
- 代理只监听回环，绝不 `0.0.0.0`；如确需外部访问，用 SSH 隧道或安全组白名单
- 密码若曾出现在聊天/日志，务必到面板轮换
- 住宅代理用于账号/采集请遵守目标平台条款；ISP 代理不等于真家宽，银行/支付类不要硬上
