#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（最多新增一个镜像）**。
#   上一轮诊断确认：经代理访问镜像站 quay.nju.edu.cn 可通（0.4s），此前的 000 是 curl 没加 -k
#   被代理自签名证书挡住；quay.io 的层数据经代理返回 200、无跳转。
#   1) 经代理从镜像站限时 60 秒下载一个约 64MB 的层，量实际速度；
#   2) 速度可用（60 秒内下完该层）则全量下载 16 层、校验、打包、docker load；
#   3) 导入后读出镜像内 vLLM / vllm-ascend / torch 版本，清理中间文件。
#   不改 Docker 配置、不重启守护进程、不碰任何现有容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

REGISTRY="${REGISTRY:-quay.nju.edu.cn}"
REPO=ascend/vllm-ascend
TAG="${TAG:-v0.23.0-openeuler}"
IMAGE="quay.io/${REPO}:${TAG}"
IMGDIR="${IMGDIR:-/home/qch/images}"
TAR="$IMGDIR/vllm-ascend-${TAG}.tar"
PROBE="$IMGDIR/.probe"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 经代理从镜像站下载并导入 ${IMAGE}（写入，仅新增镜像）"
  set +x
  # shellcheck disable=SC1090
  source /home/qch/env/set_proxy.sh
  set -x
  export PULL_INSECURE_PROXY=1

  echo
  echo "== 0. 前置 =="
  df -h /home | tail -1
  mkdir -p "$IMGDIR" "$PROBE"
  if docker images --format '{{.Repository}}:{{.Tag}}' | grep -qx "$IMAGE"; then
    echo "镜像已存在，无需导入"; exit 0
  fi

  echo
  echo "== 1. 取清单（镜像站，经代理，curl -k）=="
  BASE="https://${REGISTRY}/v2/${REPO}"
  curl -k -sS --max-time 30 -o "$PROBE/index.json" -w 'index http=%{http_code}\n' \
    -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json" \
    "$BASE/manifests/$TAG" || { echo "TAG_FAILED(取清单失败)"; rm -rf "$PROBE"; exit 3; }
  read -r ARM < <(python3 - "$PROBE/index.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(next((m["digest"] for m in d.get("manifests", []) if m.get("platform", {}).get("architecture") == "arm64"), "-"))
PY
)
  if [ "$ARM" != "-" ]; then
    curl -k -sS --max-time 30 -o "$PROBE/manifest.json" -H "Accept: application/vnd.oci.image.manifest.v1+json" \
      "$BASE/manifests/$ARM"
  else
    cp "$PROBE/index.json" "$PROBE/manifest.json"
  fi
  read -r DG SIZE NL TOTAL < <(python3 - "$PROBE/manifest.json" <<'PY'
import json, sys
ls = json.load(open(sys.argv[1]))["layers"]
t = min(ls, key=lambda l: abs(l["size"] - 64_000_000))
print(t["digest"], t["size"], len(ls), sum(l["size"] for l in ls))
PY
) || { echo "MANIFEST_FAILED"; rm -rf "$PROBE"; exit 3; }
  echo "层数=$NL 压缩总量=$(awk -v t="$TOTAL" 'BEGIN{printf "%.2f GB", t/1e9}')"
  echo "测速层=${DG:0:19} 大小=$(awk -v s="$SIZE" 'BEGIN{printf "%.1f MB", s/1e6}')"

  echo
  echo "== 2. 限时测速（60 秒）=="
  curl -k -sS --max-time 60 -o "$PROBE/layer.bin" \
    -w 'http=%{http_code} 已传=%{size_download} 字节 速度=%{speed_download} B/s 耗时=%{time_total}s\n' \
    "$BASE/blobs/$DG" | sed 's/^/   /'
  GOT=$(wc -c < "$PROBE/layer.bin" 2>/dev/null || echo 0)
  echo "60 秒内实得 $(awk -v g="$GOT" 'BEGIN{printf "%.1f MB", g/1e6}')，约 $(awk -v g="$GOT" 'BEGIN{printf "%.2f", g/60/1e6}') MB/s"
  if [ "$GOT" -ge "$SIZE" ]; then
    echo "SPEED_OK"
  else
    echo "SPEED_TOO_SLOW：60 秒内未下完测速层，停止。"
    rm -rf "$PROBE"; exit 4
  fi
  rm -rf "$PROBE"

  echo
  echo "== 3. 全量下载并打包（镜像站，经代理）=="
  python3 "$DIR/pmu/image_pull.py" --registry "$REGISTRY" --image "$IMAGE" --out "$TAR" --arch arm64
  rc=$?
  echo "download rc=$rc"
  [ -s "$TAR" ] || { echo "TAR_MISSING $TAR"; exit 1; }
  ls -la "$TAR"

  echo
  echo "== 4. 导入 Docker =="
  docker load -i "$TAR" && echo "LOAD_OK $IMAGE" || { echo "LOAD_FAILED"; exit 1; }

  echo
  echo "== 5. 核对 =="
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.ID}}' | grep -x "$IMAGE*"
  docker run --rm --entrypoint python3 "$IMAGE" -c "
import importlib.metadata as md, sys
for n in ('vllm','vllm-ascend','torch','torch-npu','transformers'):
    try: print(f'{n:14s}', md.version(n))
    except Exception: print(f'{n:14s} MISSING')
print('python', sys.version.split()[0])
" 2>&1 | head -10
  df -h / | tail -1

  echo
  echo "== 6. 清理中间文件 =="
  rm -rf "$TAR" "${TAR%.tar}.tar.blobs" && echo "removed tar and blobs"

  echo
  echo "### 完成：结果见 LOAD_OK / LOAD_FAILED / SPEED_TOO_SLOW。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
