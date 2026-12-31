#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。上轮 nvcr blob 307 重定向（未 -L）→ 带 -L 重测拉层速度。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：nvcr 拉层速度（-L 跟重定向）"
  echo

  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  export SSL_CERT_FILE=/home/qch/env/proxy_ca.pem CURL_CA_BUNDLE=/home/qch/env/proxy_ca.pem

  TOKEN=$(curl -s --max-time 30 "https://nvcr.io/proxy_auth?scope=repository:nvidia/tensorflow:pull" | python3 -c "import json,sys; print(json.load(sys.stdin).get('token',''))")
  BIG=sha256:34c2da5359398a10d9f9d037463b3089aa4251d4bb81679b6dc338ff2155bca0
  SMALL=$(python3 -c "
import json,urllib.request
" 2>/dev/null; echo)

  echo "-- 先看 307 的 Location --"
  curl -s -D - -o /dev/null --max-time 30 -H "Authorization: Bearer $TOKEN" \
    "https://nvcr.io/v2/nvidia/tensorflow/blobs/$BIG" 2>&1 | grep -iE 'HTTP/|location' | head -4

  echo "-- 最大层 3MB range（-L）--"
  curl -sL --max-time 120 -H "Authorization: Bearer $TOKEN" -r 0-3145727 \
    "https://nvcr.io/v2/nvidia/tensorflow/blobs/$BIG" -o /tmp/ngc_blob_test.bin \
    -w 'blob speed=%{speed_download} B/s size=%{size_download} code=%{http_code} time=%{time_total}\n' 2>&1 | tail -1
  ls -la /tmp/ngc_blob_test.bin 2>/dev/null
  rm -f /tmp/ngc_blob_test.bin

  echo "-- 最大层 20MB range（-L，测稳定速度）--"
  curl -sL --max-time 120 -H "Authorization: Bearer $TOKEN" -r 0-20971519 \
    "https://nvcr.io/v2/nvidia/tensorflow/blobs/$BIG" -o /tmp/ngc_blob_test.bin \
    -w 'blob speed=%{speed_download} B/s size=%{size_download} code=%{http_code} time=%{time_total}\n' 2>&1 | tail -1
  ls -la /tmp/ngc_blob_test.bin 2>/dev/null
  rm -f /tmp/ngc_blob_test.bin

  echo "-- 本机有没有 crane / skopeo / ctr --"
  for c in crane skopeo ctr podman; do command -v $c || true; done
  echo "(end)"
  echo
  echo "### 完成：nvcr 拉层速度(-L)"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
