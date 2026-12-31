#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。测经代理从 nvcr.io 拉 NGC arm64 TF 镜像层的速度（决定 18132 直接拉 vs Mac 下好传）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：测 nvcr.io 拉层速度（经代理）"
  echo

  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  export SSL_CERT_FILE=/home/qch/env/proxy_ca.pem CURL_CA_BUNDLE=/home/qch/env/proxy_ca.pem

  TOKEN=$(curl -s --max-time 30 "https://nvcr.io/proxy_auth?scope=repository:nvidia/tensorflow:pull" | python3 -c "import json,sys; print(json.load(sys.stdin).get('token',''))")
  echo "token_len=${#TOKEN}"

  # 取 arm64 manifest
  curl -s --max-time 30 -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
    "https://nvcr.io/v2/nvidia/tensorflow/manifests/25.02-tf2-py3" -o /tmp/ngc_idx.json
  ARM=$(python3 - <<'PY'
import json
d=json.load(open('/tmp/ngc_idx.json'))
for m in d['manifests']:
    if m['platform']['architecture']=='arm64': print(m['digest'])
PY
)
  echo "arm64 digest=$ARM"
  curl -s --max-time 60 -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
    "https://nvcr.io/v2/nvidia/tensorflow/manifests/$ARM" -o /tmp/ngc_arm.json
  python3 - <<'PY'
import json
d=json.load(open('/tmp/ngc_arm.json'))
ls=sorted(d['layers'], key=lambda l:-l['size'])
print("layers:", len(ls), "total GB:", round(sum(l['size'] for l in ls)/1e9,2))
for l in ls[:3]: print("  top:", round(l['size']/1e6), "MB", l['digest'][:30])
PY
  # 测最大层的下载速度（3MB range）
  BIG=$(python3 -c "
import json
d=json.load(open('/tmp/ngc_arm.json'))
print(max(d['layers'], key=lambda l:l['size'])['digest'])")
  echo "test layer=$BIG"
  curl -s --max-time 60 -H "Authorization: Bearer $TOKEN" -r 0-3145727 \
    "https://nvcr.io/v2/nvidia/tensorflow/blobs/$BIG" -o /tmp/ngc_blob_test.bin \
    -w 'blob speed=%{speed_download} B/s size=%{size_download} code=%{http_code} time=%{time_total}\n' 2>&1 | tail -2
  ls -la /tmp/ngc_blob_test.bin 2>/dev/null
  rm -f /tmp/ngc_blob_test.bin

  echo "-- 测试小层完整下载（最小的层）--"
  SMALL=$(python3 -c "
import json
d=json.load(open('/tmp/ngc_arm.json'))
print(min(d['layers'], key=lambda l:l['size'])['digest'])")
  curl -s --max-time 60 -H "Authorization: Bearer $TOKEN" \
    "https://nvcr.io/v2/nvidia/tensorflow/blobs/$SMALL" -o /tmp/ngc_small.bin \
    -w 'small speed=%{speed_download} B/s size=%{size_download} code=%{http_code}\n' 2>&1 | tail -1
  rm -f /tmp/ngc_small.bin

  echo
  echo "-- 本机有没有 crane / skopeo / ctr --"
  for c in crane skopeo ctr podman; do command -v $c || true; done
  echo "(end)"
  echo
  echo "### 完成：nvcr 拉层速度"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
