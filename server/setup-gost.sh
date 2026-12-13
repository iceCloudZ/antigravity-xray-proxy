#!/usr/bin/env bash
# 在香港 VPS 上安装 gost，并生成「本地端口 -> Decodo 静态住宅」的转发服务。
#
# 用法：
#   sudo DECODO_USER=xxx DECODO_PASS=xxx DECODO_HOST=isp.decodo.com \
#        LOCAL_PORTS="1080 1081 1082" UPSTREAM_PORTS="10001 10002 10003" \
#        bash setup-gost.sh
#
# 说明：
# - 只监听 127.0.0.1，不对公网暴露
# - 每个本地端口对应一个上游端口，HTTP 端口 = 本地端口 + 80
# - 凭据写入 /etc/gost/resi.env（600），由 systemd EnvironmentFile 注入
set -euo pipefail

: "${DECODO_USER:?need DECODO_USER}"
: "${DECODO_PASS:?need DECODO_PASS}"
: "${DECODO_HOST:=isp.decodo.com}"
: "${LOCAL_PORTS:=1080 1081 1082}"
: "${UPSTREAM_PORTS:=10001 10002 10003}"

read -r -a locals <<<"$LOCAL_PORTS"
read -r -a ups <<<"$UPSTREAM_PORTS"

if [ "${#locals[@]}" -ne "${#ups[@]}" ]; then
  echo "LOCAL_PORTS 与 UPSTREAM_PORTS 数量不一致" >&2
  exit 1
fi

# 1. 安装 gost（已安装则跳过）
if ! command -v gost >/dev/null 2>&1; then
  tmp=$(mktemp -d)
  url=$(curl -fsSL https://api.github.com/repos/go-gost/gost/releases/latest |
    grep -o 'https://[^"]*linux_amd64.tar.gz' | head -1)
  if [ -z "$url" ]; then
    echo "找不到 gost linux_amd64 发布包（GitHub API 可能被限流）" >&2
    exit 1
  fi
  curl -fsSL -o "$tmp/gost.tgz" "$url"
  tar xzf "$tmp/gost.tgz" -C "$tmp"
  bin=$(find "$tmp" -maxdepth 2 -name gost -type f | head -1)
  install -m755 "$bin" /usr/local/bin/gost
  rm -rf "$tmp"
fi
gost -V

# 2. 凭据
install -d -m 700 /etc/gost
umask 077
cat >/etc/gost/resi.env <<EOF
DECODO_USER=$DECODO_USER
DECODO_PASS=$DECODO_PASS
DECODO_HOST=$DECODO_HOST
EOF
chmod 600 /etc/gost/resi.env

# 3. systemd unit
for i in "${!locals[@]}"; do
  lp=${locals[$i]}
  up=${ups[$i]}
  hp=$((lp + 80))
  cat >"/etc/systemd/system/gost-resi-$lp.service" <<EOF
[Unit]
Description=gost residential egress 127.0.0.1:$lp -> $DECODO_HOST:$up
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/gost/resi.env
ExecStart=/usr/local/bin/gost -L socks5://127.0.0.1:$lp -L http://127.0.0.1:$hp -F http://\${DECODO_USER}:\${DECODO_PASS}@\${DECODO_HOST}:$up
Restart=always
RestartSec=3
LimitNOFILE=65535
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF
done

systemctl daemon-reload
for lp in "${locals[@]}"; do
  systemctl enable --now "gost-resi-$lp"
done

# 4. 验证
sleep 1
for lp in "${locals[@]}"; do
  printf "%s -> " "$lp"
  curl -s --max-time 20 -x "socks5h://127.0.0.1:$lp" \
    "https://ip.decodo.com/json?provider=IPinfo" |
    grep -o '"ip": "[0-9.]*"' || echo FAIL
done
