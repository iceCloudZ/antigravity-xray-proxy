#!/usr/bin/env bash
# 单个出口的验收：出口 IP、ASN、类型、风险分、黑名单
# 用法： ./verify.sh 'socks5h://user:pass@host:port'
set -u

P="${1:?usage: verify.sh <proxy-url>}"

echo "== egress =="
IP=$(curl -s --max-time 25 -x "$P" https://ipinfo.io/ip)
echo "$IP"

echo "== ipinfo =="
curl -s --max-time 25 -x "$P" "https://ipinfo.io/$IP/json"
echo

echo "== ip-api =="
curl -s --max-time 25 "http://ip-api.com/json/$IP?fields=query,country,city,isp,as,asname,reverse,hosting,proxy,mobile"
echo

echo "== scamalytics =="
curl -s --max-time 25 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64)" \
  "https://scamalytics.com/ip/$IP" |
  grep -oE '"(score|risk)":"[^"]+"' | sort -u

echo "== cloudflare trace =="
curl -s --max-time 25 -x "$P" https://www.cloudflare.com/cdn-cgi/trace |
  grep -E "^(ip|loc|colo)="
