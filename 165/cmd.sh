#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。
#   1) 前端事件对照（修正取行）：原始事件码与通用事件名逐个单独采，读出实际计数；
#      并对照 165 特有的 if_is_stall / exe_stall_cycle / mem_stall_* 等事件；
#   2) Docker 守护进程的代理配置现状（只查看，不修改）；
#   3) 本机可用的下载/导入工具（skopeo / podman / crane / ctr / curl / python）。
# 不改 Docker 配置、不重启守护进程、不拉镜像、不碰任何容器、不占 NPU。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 前端事件对照（修正）+ Docker 代理与下载工具现状（只读）"

  echo
  echo "== 1. 前端事件对照（只读，CPU 自旋）=="
  echo "-- perf list 里 165 的停顿类事件完整条目 --"
  perf list 2>/dev/null | grep -iE "stall|slot|frontend|backend|if_|exe_|fetch|flush|rob" | sed 's/  */ /g' | head -40
  echo
  echo "-- 原始事件码在 perf list 里的登记情况（0x2011 / 0x2012 / 0x0011）--"
  for code in 0x2011 0x2012 0x0011 0x001b 0x0008; do
    hit=$(grep -rhiE "event[=: ]+${code}\b|^\s*${code}\b" /sys/bus/event_source/devices/armv8_pmuv3_0/events 2>/dev/null | head -2 | tr '\n' ';')
    printf '%-8s sysfs登记: %s\n' "$code" "${hit:-无}"
  done
  echo "-- 逐个事件单独采 2 秒，取计数行 --"
  W=$DIR/tmp/evcheck; rm -rf "$W"; mkdir -p "$W"
  python3 -c "
import time
t=time.time(); x=0
while time.time()-t<90: x+=1
" &
  SP=$!
  sleep 0.5
  TID=$(ps -o tid= -p "$SP" | tr -d ' ')
  echo "spin pid=$SP tid=$TID"
  for spec in \
      "raw_0x2011:armv8_pmuv3_0/event=0x2011/" \
      "raw_0x2012:armv8_pmuv3_0/event=0x2012/" \
      "raw_0x0011:armv8_pmuv3_0/event=0x0011/" \
      "raw_0x0008:armv8_pmuv3_0/event=0x0008/" \
      "raw_0x001b:armv8_pmuv3_0/event=0x001b/" \
      "name_stall_frontend:stall_frontend" \
      "name_stall_backend:stall_backend" \
      "name_if_is_stall:if_is_stall" \
      "name_exe_stall_cycle:exe_stall_cycle" \
      "name_mem_stall_anyload:mem_stall_anyload" \
      "name_hw_frontend:stalled-cycles-frontend" \
      "name_hw_backend:stalled-cycles-backend" ; do
    label=${spec%%:*}; ev=${spec#*:}
    out=$(perf stat -t "$TID" -e "$ev" -- sleep 2 2>&1)
    line=$(echo "$out" | grep -E "^\s*[0-9][0-9,]*\s" | head -1 | sed 's/  */ /g')
    err=$(echo "$out" | grep -iE "not supported|syntax error|Error|invalid" | head -1)
    if [ -n "$line" ]; then
      printf '%-24s %s\n' "$label" "$line"
    else
      printf '%-24s [无计数] %s\n' "$label" "$err"
    fi
  done
  kill "$SP" 2>/dev/null; wait "$SP" 2>/dev/null
  rm -rf "$W"

  echo
  echo "== 2. Docker 守护进程代理配置（只查看）=="
  echo "-- systemd drop-in 里的代理 --"
  grep -rsHE "proxy|PROXY" /etc/systemd/system/docker.service.d/ 2>/dev/null || echo "(无 drop-in 代理配置)"
  echo "-- 守护进程进程环境里的代理变量名 --"
  DPID=$(systemctl show -p MainPID --value docker 2>/dev/null)
  echo "docker MainPID=$DPID"
  [ -n "$DPID" ] && [ "$DPID" != 0 ] && tr '\0' '\n' < "/proc/$DPID/environ" 2>/dev/null | grep -iE "proxy" | sed -E 's#(://)[^@/]*@#\1<cred>@#' | head -6
  echo "-- 守护进程启动参数 --"
  [ -n "$DPID" ] && [ "$DPID" != 0 ] && tr '\0' ' ' < "/proc/$DPID/cmdline" 2>/dev/null; echo
  echo "-- daemon.json 里是否配了 proxies --"
  grep -nE "proxies|httpProxy|httpsProxy|noProxy" /etc/docker/daemon.json 2>/dev/null || echo "(daemon.json 未配 proxies)"

  echo
  echo "== 3. 可用的下载/导入工具 =="
  for t in skopeo podman crane ctr nerdctl oras regctl curl wget python3 pigz gzip; do
    p=$(command -v "$t" 2>/dev/null)
    printf '%-8s %s\n' "$t" "${p:-(无)}"
  done
  echo "-- python 的 ssl/urllib 是否可用（手动拉取清单用）--"
  python3 -c "import ssl, urllib.request, json, hashlib; print('py ok', ssl.OPENSSL_VERSION)" 2>&1
  echo "-- 代理能否取到 quay 的 token 与清单（curl，只读）--"
  (
    set +x
    # shellcheck disable=SC1090
    source /home/qch/env/set_proxy.sh
    code=$(curl -sS -o "$DIR/tmp/qtoken.json" -w '%{http_code}' --max-time 20 \
      "https://quay.io/v2/auth?service=quay.io&scope=repository:ascend/vllm-ascend:pull" 2>&1)
    echo "token http=$code"
    [ -s "$DIR/tmp/qtoken.json" ] && python3 -c "
import json
d=json.load(open('$DIR/tmp/qtoken.json'))
t=d.get('token','')
print('token len', len(t))
" 2>&1
    TOK=$(python3 -c "import json;print(json.load(open('$DIR/tmp/qtoken.json')).get('token',''))" 2>/dev/null)
    if [ -n "$TOK" ]; then
      code=$(curl -sS -o "$DIR/tmp/qmanifest.json" -w '%{http_code}' --max-time 20 \
        -H "Authorization: Bearer $TOK" \
        -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json" \
        "https://quay.io/v2/ascend/vllm-ascend/manifests/v0.23.0-openeuler" 2>&1)
      echo "manifest http=$code size=$(wc -c < "$DIR/tmp/qmanifest.json" 2>/dev/null)"
      python3 -c "
import json
d=json.load(open('$DIR/tmp/qmanifest.json'))
print('mediaType:', d.get('mediaType'))
if 'manifests' in d:
    for m in d['manifests']:
        print('  arch', m.get('platform',{}).get('architecture'), m.get('platform',{}).get('os'), m['digest'][:24])
if 'layers' in d:
    tot=sum(l.get('size',0) for l in d['layers'])
    print('  layers', len(d['layers']), 'total GB', round(tot/1e9,2))
" 2>&1 | head -12
    fi
    rm -f "$DIR/tmp/qtoken.json"
  )

  echo
  echo "### 完成：以上均为只读。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
