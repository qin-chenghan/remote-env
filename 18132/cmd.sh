#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读探测**。MMoE GPU 走 NGC arm64 镜像前，确认 docker 能否拉镜像：
#   docker daemon 代理配置、docker pull 小镜像测试、nvcr.io 经代理拉 manifest（curl）、磁盘余量。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：docker 拉镜像能力探测（NGC arm64 路径）"
  echo

  echo "===== 1. docker daemon 代理配置 ====="
  cat /etc/docker/daemon.json 2>/dev/null || echo "(无 daemon.json)"
  ls -la /etc/systemd/system/docker.service.d/ 2>/dev/null || echo "(无 drop-in)"
  for f in /etc/systemd/system/docker.service.d/*.conf /etc/default/docker /etc/sysconfig/docker; do
    [[ -f "$f" ]] && { echo "-- $f"; cat "$f"; }
  done
  echo "-- docker 进程 env（proxy 相关）--"
  pid=$(pgrep -x dockerd | head -1); echo "dockerd pid=$pid"
  [[ -n "$pid" ]] && tr '\0' '\n' < /proc/$pid/environ | grep -i proxy | head -5 || echo "(无)"
  echo "-- docker 版本 / experimental --"
  docker version --format '{{.Server.Version}}' 2>&1 | head -2
  DOCKER_CLI_EXPERIMENTAL=enabled docker version --format '{{.Client.Version}}' 2>&1 | head -2
  echo "-- 磁盘余量（/var/lib/docker 所在）--"
  df -h / /var/lib/docker 2>/dev/null | tail -2
  echo

  echo "===== 2. 本机 docker pull 小镜像测试（hello-world，看能否联网）====="
  timeout 90 docker pull hello-world 2>&1 | tail -5
  echo "pull_rc=$?"
  echo

  echo "===== 3. 经代理 curl 拉 nvcr.io arm64 manifest（只读，不下载层）====="
  ( source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
    export SSL_CERT_FILE=/home/qch/env/proxy_ca.pem CURL_CA_BUNDLE=/home/qch/env/proxy_ca.pem
    TOKEN=$(curl -s --max-time 30 "https://nvcr.io/proxy_auth?scope=repository:nvidia/tensorflow:pull" | python3 -c "import json,sys; print(json.load(sys.stdin).get('token',''))" 2>/dev/null)
    echo "token_len=${#TOKEN}"
    curl -s --max-time 30 -H "Authorization: Bearer $TOKEN" \
      -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
      "https://nvcr.io/v2/nvidia/tensorflow/manifests/25.02-tf2-py3" -o /tmp/ngc_idx.json -w 'idx_http=%{http_code} size=%{size_download}\n'
    python3 - <<'PY'
import json
try:
    d=json.load(open('/tmp/ngc_idx.json'))
    for m in d.get('manifests',[]):
        p=m.get('platform',{})
        print("  ", p.get('architecture'), p.get('os'), m.get('digest','')[:20])
except Exception as e: print("parse err", e)
PY
  )
  echo

  echo "===== 4. Jetson wheel 是否在本机 ====="
  ls -la /home/qch/transfer/*.whl /home/qch/*.whl 2>/dev/null | head -5 || echo "(无)"

  echo
  echo "### 完成：docker 拉镜像能力探测"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
