#!/usr/bin/env bash
# 在香港 VPS 上为每台设备分配一个独立的 VLESS 用户，并由服务端决定它走哪个住宅出口。
# 客户端因此只需要一条普通的 VLESS 出站（无需链式），也不可能走错出口。
#
# 用法：
#   sudo bash setup-device-exits.sh desktop=1081 laptop=1080
#   sudo bash setup-device-exits.sh --dry-run desktop=1081      # 只校验并预览，不落地
#   sudo 默认清空环境变量；要传 DRY_RUN / XRAY_BIN / XRAY_CONFIG / INBOUND_TAGS 时写成 sudo env 名称=值 bash ...
#
# 说明：
# - 每个设备对应 email 为 "<设备名>-resi" 的 VLESS 用户；首次创建时生成 UUID，重复执行不会更换
# - 出站按端口复用：已有指向 127.0.0.1:<端口> 的 socks 出站就直接复用，否则新建 resi-<端口>
# - 路由：该用户的 TCP 全部走对应出口；发往 Google 域名的 UDP（QUIC）丢弃，让客户端回落到 TCP
# - 只改 INBOUND_TAGS 指定的入站（默认 vless-443）；其它用户、出站与规则不动
# - 写入前先 xray -test，失败不落地；自动备份 config.json.bak-device-exits-<时间戳>
# 前置：已按 server/setup-gost.sh 部署 gost，并按 server/xray-finalrules.snippet.json 放行回环端口
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "请用 sudo 运行" >&2; exit 1; }

# --dry-run 走命令行参数，不只靠环境变量：sudo 默认清空环境，`DRY_RUN=1 sudo bash ...` 里的 DRY_RUN 到不了脚本，
# 会当成正式执行直接写入并重启（2026-12-13 实际踩到）
DRY_RUN="${DRY_RUN:-0}"
args=()
for a in "$@"; do
    if [ "$a" = "--dry-run" ]; then DRY_RUN=1; else args+=("$a"); fi
done
[ ${#args[@]} -gt 0 ] || { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

export XRAY_BIN="${XRAY_BIN:-/usr/local/bin/xray}"
CONFIG="${XRAY_CONFIG:-/usr/local/etc/xray/config.json}"
read -r -a INBOUNDS <<<"${INBOUND_TAGS:-vless-443}"
[ -x "$XRAY_BIN" ] || { echo "找不到 xray：$XRAY_BIN（可用 XRAY_BIN= 指定）" >&2; exit 1; }
[ -f "$CONFIG" ] || { echo "找不到配置：$CONFIG（可用 XRAY_CONFIG= 指定）" >&2; exit 1; }

# 文件名必须以 .json 结尾：Xray 靠扩展名判断配置格式
tmp="$(mktemp "${CONFIG}.device-exits.XXXXXX.json")"
trap 'rm -f "$tmp"' EXIT

# 1. 在副本上合并，不碰原配置
SUMMARY="$(python3 - "$CONFIG" "$tmp" "${INBOUNDS[@]}" -- "${args[@]}" <<'PY'
import json, os, re, subprocess, sys
from collections import OrderedDict

args = sys.argv[1:]
sep = args.index("--")
config_path, out_path, in_tags, device_args = args[0], args[1], args[2:sep], args[sep + 1:]

devices = []
for a in device_args:
    name, _, port = a.partition("=")
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,23}", name) or not port.isdigit() or not 0 < int(port) < 65536:
        sys.exit(f"参数格式应为 设备名=端口（小写字母、数字、连字符），收到：{a}")
    devices.append((name, int(port)))
if not devices:
    sys.exit("至少指定一个 设备名=端口")

with open(config_path) as f:
    cfg = json.load(f)

inbounds = []
for tag in in_tags:
    found = [i for i in cfg.get("inbounds", []) if i.get("tag") == tag]
    if not found or found[0].get("protocol") != "vless":
        sys.exit(f"找不到 VLESS 入站 {tag}")
    inbounds.append(found[0])

outbounds = cfg.setdefault("outbounds", [])
rules = cfg.setdefault("routing", {}).setdefault("rules", [])

summary = []
for name, port in devices:
    email = f"{name}-resi"
    ids = {c["id"] for ib in inbounds for c in ib["settings"]["clients"] if c.get("email") == email}
    created = not ids
    uid = sorted(ids)[0] if ids else subprocess.check_output([os.environ["XRAY_BIN"], "uuid"], text=True).strip()
    for ib in inbounds:
        clients = ib["settings"]["clients"]
        clients[:] = [c for c in clients if c.get("email") != email]
        flow = next((c.get("flow") for c in clients if c.get("flow")), "xtls-rprx-vision")
        clients.append(OrderedDict([("id", uid), ("flow", flow), ("email", email)]))

    tag = next((o["tag"] for o in outbounds if o.get("protocol") == "socks" and any(
        s.get("address") in ("127.0.0.1", "localhost") and s.get("port") == port
        for s in o.get("settings", {}).get("servers", []))), None)
    if tag is None:
        tag = f"resi-{port}"
        outbounds.append(OrderedDict([("tag", tag), ("protocol", "socks"),
                                      ("settings", {"servers": [{"address": "127.0.0.1", "port": port}]})]))
    summary.append(OrderedDict([("device", name), ("email", email), ("uuid", uid), ("created", created),
                                ("port", port), ("outbound", tag)]))

# 发往 Google 的 UDP 沿用配置里已有的域名表（没有则用内置的），避免同一台机器上两套清单。
# 内置表须与 config*.template.json 的客户端白名单保持一致（客户端另有一条 domain:ipinfo.io，仅供出口自检）
udp_domains = next((r["domain"] for r in rules
                    if r.get("network") == "udp" and r.get("domain") and r.get("outboundTag") == "block"), None) or [
    "domain:google.com", "domain:googleapis.com", "domain:gstatic.com", "domain:googleusercontent.com",
    "domain:gvt1.com", "domain:gvt2.com", "domain:withgoogle.com", "domain:pki.goog", "domain:goog",
    "domain:g.co", "domain:ggpht.com", "domain:google.dev", "domain:youtube.com", "domain:ytimg.com",
    "domain:googlevideo.com", "domain:1e100.net", "domain:recaptcha.net", "domain:gmail.com",
    "domain:appspot.com", "domain:antigravity.google", "keyword:google",
]

managed = {d["email"] for d in summary}
rules[:] = [r for r in rules if not (set(r.get("user") or []) & managed)]
fresh = []
for d in summary:
    fresh.append(OrderedDict([("type", "field"), ("user", [d["email"]]), ("network", "udp"),
                              ("domain", udp_domains), ("outboundTag", "block")]))
    fresh.append(OrderedDict([("type", "field"), ("user", [d["email"]]), ("network", "tcp"),
                              ("outboundTag", d["outbound"])]))
rules[:0] = fresh

with open(out_path, "w") as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
    f.write("\n")

print(json.dumps(summary, ensure_ascii=False))
PY
)"

# 2. 校验副本
if ! "$XRAY_BIN" run -test -format json -c "$tmp" >/dev/null 2>&1; then
    "$XRAY_BIN" run -test -format json -c "$tmp" 2>&1 | tail -n 3 >&2 || true
    echo "新配置未通过 xray -test，未做任何修改" >&2
    exit 1
fi

show() {
    printf '%s' "$SUMMARY" | python3 -c '
import json, subprocess, sys
for d in json.load(sys.stdin):
    ip = "?"
    try:
        ip = subprocess.check_output(["curl", "-s", "--max-time", "8", "-x", "socks5h://127.0.0.1:%d" % d["port"],
                                      "https://api.ipify.org"], text=True).strip() or "?"
    except Exception:
        pass
    state = "新建 UUID" if d["created"] else "沿用已有 UUID"
    print("  %-8s 用户=%-16s UUID=%s  经 %s -> 127.0.0.1:%s -> %s  [%s]" % (
        d["device"], d["email"], d["uuid"], d["outbound"], d["port"], ip, state))
'
}
show
if [ "${DRY_RUN:-0}" = "1" ]; then
    echo "DRY_RUN=1：新配置已通过校验，但未写入。"
    exit 0
fi

# 3. 备份、原子替换、重启；起不来就回滚
echo "正式执行：写入 $CONFIG 并重启 xray（只想预览请加 --dry-run）"
backup="${CONFIG}.bak-device-exits-$(date +%s)"
cp -p "$CONFIG" "$backup"
chown --reference="$CONFIG" "$tmp"
chmod --reference="$CONFIG" "$tmp"
mv -f "$tmp" "$CONFIG"
rollback() {
    echo "xray 未能正常运行，已恢复原配置" >&2
    cp -p "$backup" "$CONFIG"
    systemctl restart xray || true
    exit 1
}
systemctl restart xray || rollback
sleep 1
systemctl is-active --quiet xray || rollback

echo "已生效（备份：$backup）。UUID 是登录凭据，只写进对应设备的客户端配置，不要外传。"
