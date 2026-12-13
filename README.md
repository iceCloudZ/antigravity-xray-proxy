# Antigravity & Gemini 纯净 Xray 代理部署套件（Windows）

极简、无 TUN、免 Clash/Proxifier 的 Windows 原生 Xray-core 部署方案：
- 仅代理 Google / Antigravity / Gemini 相关域名白名单，其余流量全部直连（`direct`）。
- 使用 **Windows 任务计划程序** 无窗口开机自启 + 崩溃自动重启。
- 提供 **启动前自检脚本**：打开 Antigravity 或终端运行 `gemini` 前自动检查 `127.0.0.1:<HTTP_PORT>`，未启动自动拉起、自动校验 WinINET 系统代理、并为 `gemini` CLI 临时注入 `HTTP_PROXY`/`HTTPS_PROXY`。
- 仓库内**不含任何节点密钥或私密信息**，全部通过参数或本地 `.env` 注入。

## 文件结构

| 文件 | 作用 |
|---|---|
| `config.template.json` | 参数化的 Xray 配置模板（VLESS + XTLS-Vision + Reality + Google 白名单分流） |
| `.env.example` | 参数样例（复制为 `.env` 填写，`.env` 已被 `.gitignore` 忽略） |
| `scripts/install.ps1` | 一键安装脚本：下载 Xray、渲染配置、注册计划任务、开启系统代理、建快捷方式、写入 PowerShell `gemini` 封装并自测 |
| `scripts/ensure-proxy.ps1` | 通用代理自检与自动拉起脚本 |
| `scripts/launch-antigravity.ps1` | Antigravity 前置自检启动器 |
| `scripts/start-proxy.cmd` | 手动启动兜底脚本 |
| `config.residential.template.json` | 带住宅链式出站的配置模板（可选） |
| `server/setup-gost.sh` | 香港 VPS 一键部署 gost 住宅转发 |
| `docs/residential-egress.md` | 住宅出口完整说明（架构/部署/运维） |
| `tools/pw_hk.py` | Playwright 香港环境（时区/语言/WebRTC） |
| `tools/verify-egress.sh` | 出口 IP 与纯净度验收脚本 |
| `vendor/` | 随仓库附带的官方 Xray 发布包（v26.11.9）与校验文件，见 [`vendor/README.md`](vendor/README.md) |

## 快速部署（方式一：命令行传参）

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<你的节点IP或域名>" `
  -ServerPort 443 `
  -VlessUuid "<你的VLESS_UUID>" `
  -RealityPublicKey "<你的Reality公钥>" `
  -RealityShortId "<你的shortId>" `
  -RealityServerName "www.tesla.com"
```

## 快速部署（方式二：使用 `.env`）

```powershell
Copy-Item .env.example .env
# 编辑 .env 填入节点参数
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

## Xray 从哪里来

安装脚本按这个顺序取 `xray.exe`：

1. 安装目录里已有 → 直接用。
2. 仓库自带 `vendor\Xray-windows-64.zip`（官方 v26.11.9 发布包，未修改）→ 校验 `vendor\SHA256SUMS` 后解压出 `xray.exe`。这一步不联网，适合 GitHub Releases 下载不通的网络。
3. 都没有 → 从 GitHub Releases 下载最新版（加了 `-SkipDownload` 则直接报错）。

## 参数列表

| 参数 / 环境变量 | 默认值 | 说明 |
|---|---|---|
| `-ServerAddress` / `SERVER_ADDRESS` | （必填） | VLESS 服务器 IP 或域名 |
| `-ServerPort` / `SERVER_PORT` | `443` | 服务器端口 |
| `-VlessUuid` / `VLESS_UUID` | （必填） | VLESS 用户 UUID |
| `-RealityPublicKey` / `REALITY_PUBLIC_KEY` | （必填） | Reality 公钥 |
| `-RealityShortId` / `REALITY_SHORT_ID` | （必填） | Reality shortId |
| `-RealityServerName` / `REALITY_SERVER_NAME` | `www.tesla.com` | Reality SNI |
| `-HttpPort` / `HTTP_PORT` | `7890` | 本地 HTTP 代理端口 |
| `-SocksPort` / `SOCKS_PORT` | `1080` | 本地 SOCKS5 代理端口 |
| `-ExpectedEgressIp` / `EXPECTED_EGRESS_IP` | 空 | 安装自检里显示的预期出口 IP（服务端按设备分配出口时填，仅用于显示） |
| `-InstallDir` / `INSTALL_DIR` | `%USERPROFILE%\xray` | Xray 安装目录 |
| `-TaskName` / `TASK_NAME` | `Xray-Antigravity-Proxy` | Windows 计划任务名称 |
| `-Residential` / `RESIDENTIAL=1` | 关闭 | 启用住宅链式出站 |
| `-ResidentialUpstreamPort` / `RESIDENTIAL_UPSTREAM_PORT` | `1080` | 服务器回环上的 gost 端口（1080/1081/1082 对应不同出口 IP） |
| `-ResidentialSocksPort` / `RESIDENTIAL_SOCKS_PORT` | `1085` | 本机住宅 SOCKS5 入口 |
| `-ResidentialHttpPort` / `RESIDENTIAL_HTTP_PORT` | `7891` | 本机住宅 HTTP 入口 |
| `-ResidentialGoogle` / `RESIDENTIAL_GOOGLE=1` | 关闭 | 原 Google 白名单流量也走住宅出口（本机固定用一个出口 IP 时用；隐含 `-Residential`） |

## 白名单（哪些域名走代理）

走代理的只有一张 Google 域名表，放在三处，修改时保持一致：

| 位置 | 用途 |
|---|---|
| `config.template.json`、`config.residential.template.json` | 客户端分流；另含 `domain:ipinfo.io`，仅供出口自检 |
| `server/setup-device-exits.sh` | 服务端丢弃发往 Google 的 UDP（QUIC） |

`domain:youtube.com` 匹配所有子域（含 `accounts.youtube.com`），`keyword:google` 匹配任何含 `google` 的域名。
**不含 `google` 字样的 Google 域名必须逐个列出**（如 `youtube.com`、`ytimg.com`、`googlevideo.com`、`gmail.com`、`appspot.com`、`1e100.net`），
漏掉的会按兜底规则直连，在国内表现为打不开。

某个站点没走代理时，先看它在不在这张表里，改完模板后重新执行安装即可生效。

## 按设备分配出口（推荐）

出口由**服务端**决定：每台设备一个独立的 VLESS 用户，服务器按用户把流量送到对应的住宅出口。
客户端只需要普通配置（不用 `-Residential*`），每个新连接少 2 个跨海往返，也不可能走错出口。

前置条件与下一节相同（VPS 已部署 gost 并放行回环端口），然后给设备分配出口。重复执行是安全的，不会更换已分配的 UUID：

```bash
sudo bash server/setup-device-exits.sh desktop=1081 laptop=1080
```

每台设备用各自分到的 UUID 走普通安装：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<IP>" -VlessUuid "<该设备的 UUID>" `
  -RealityPublicKey "<PUB>" -RealityShortId "<SHORTID>" `
  -ExpectedEgressIp "<该设备的出口 IP>"     # 可选，仅用于自检显示
```

细节见 [`docs/residential-egress.md`](docs/residential-egress.md) 的「按设备分配出口」一节。

## 住宅出口扩展（可选）

在原「Google 白名单 → 香港直出」之外，可增加一条**全流量 → 香港住宅 IP** 的链式出站：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<IP>" -VlessUuid "<UUID>" `
  -RealityPublicKey "<PUB>" -RealityShortId "<SHORTID>" `
  -Residential -ResidentialUpstreamPort 1080 `
  -ResidentialSocksPort 1085 -ResidentialHttpPort 7891
```

前置条件：香港 VPS 已按 [`server/setup-gost.sh`](server/setup-gost.sh) 部署 gost，并按
[`server/xray-finalrules.snippet.json`](server/xray-finalrules.snippet.json) 放行回环端口。

也可以不改服务端，在客户端做链式（每个新连接会多 2 个跨海往返）：想让本机 Antigravity / Gemini 的 Google 流量固定走某一个出口 IP（其它流量照旧直连），加 `-ResidentialGoogle`：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
  -ServerAddress "<IP>" -VlessUuid "<UUID>" `
  -RealityPublicKey "<PUB>" -RealityShortId "<SHORTID>" `
  -ResidentialGoogle -ResidentialUpstreamPort 1081   # 1080/1081/1082 各对应一个出口 IP
```

多台设备各用一个出口 IP 时，每台选不同的 `ResidentialUpstreamPort`。

完整背景、验货数据与运维说明见 [`docs/residential-egress.md`](docs/residential-egress.md)，
排查记录见 [`docs/residential-session-log.md`](docs/residential-session-log.md)。

## 日常使用

- **打开 Antigravity**：双击桌面 `Antigravity-Proxy` 快捷方式（自动先检代理再启动）。
- **打开 Gemini CLI**：在 PowerShell 中直接执行 `gemini`（自动先检代理并临时注入代理环境变量）。
