#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（最多新增一个镜像）**。
#   165 没有直连外网，所有访问都走 /home/qch/env/set_proxy.sh（cntlm 转到 Windows 机器再出去）。
#   quay.io 走代理时层数据会被 302 跳到别的主机并卡住；改走镜像站 quay.nju.edu.cn，
#   它直接给层数据、不跳转（165 本地的 vllm-ascend:v0.13.0rc3 / v0.18.0rc1 就来自这里）。
#   1) 查镜像站有无 v0.23.0-openeuler；有则限时试下载一个 ~64MB 的层，量实际速度；
#   2) 速度可用就用 image_pull.py 全量下载、打包、docker load；
#   3) 不改 Docker 配置、不重启守护进程、不碰任何现有容器。
#   代理返回自签名证书，脚本跳过证书校验；每一层仍按 sha256 与清单比对。
#   速度不可用就停止并报告，不做其他尝试。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

REGISTRY="${REGISTRY:-quay.nju.edu.cn}"
REPO=ascend/vllm-ascend
TAG="${TAG:-v0.23.0-openeuler}"
IMAGE="quay.io/${REPO}:${TAG}"          # 导入后的镜像名保持与官方一致
IMGDIR="${IMGDIR:-/home/qch/images}"
TAR="$IMGDIR/vllm-ascend-${TAG}.tar"
PROBE="$IMGDIR/.probe"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 经代理从镜像站 ${REGISTRY} 下载并导入 ${IMAGE}（写入，仅新增镜像）"
  # 全程走代理：165 无直连外网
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
  echo "== 1. 镜像站是否有该标签（走代理）=="
  BASE="https://${REGISTRY}/v2/${REPO}"
  code=$(curl -s -o "$PROBE/token.json" -w '%{http_code}' --max-time 30 \
    "https://${REGISTRY}/v2/auth?service=${REGISTRY}&scope=repository:${REPO}:pull" 2>/dev/null)
  echo "auth http=$code"
  TOK=$(python3 -c "import json;print(json.load(open('$PROBE/token.json')).get('token',''))" 2>/dev/null)
  [ -z "$TOK" ] && TOK=""
  ACC_IDX="application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json"
  ACC_MAN="application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json"
  code=$(curl -s -o "$PROBE/index.json" -w '%{http_code}' --max-time 30 \
    ${TOK:+-H "Authorization: Bearer $TOK"} -H "Accept: $ACC_IDX" "$BASE/manifests/$TAG")
  echo "index http=$code size=$(wc -c < "$PROBE/index.json" 2>/dev/null) 字节"
  [ "$code" = 200 ] || { echo "镜像站无此标签或不可达：TAG_FAILED $TAG"; rm -rf "$PROBE"; exit 3; }
  read -r ARM DG SIZE < <(python3 - "$PROBE/index.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
if "manifests" in d:
    arm = next(m["digest"] for m in d["manifests"] if m.get("platform", {}).get("architecture") == "arm64")
    print(arm, "-", "-")
else:
    print("-", "-", "-")
PY
)
  if [ "$ARM" != "-" ]; then
    curl -s --max-time 30 ${TOK:+-H "Authorization: Bearer $TOK"} -H "Accept: $ACC_MAN" \
      "$BASE/manifests/$ARM" -o "$PROBE/manifest.json"
  else
    cp "$PROBE/index.json" "$PROBE/manifest.json"; ARM="$TAG"
  fi
  read -r DG SIZE TOTAL < <(python3 - "$PROBE/manifest.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
ls = d["layers"]
t = min(ls, key=lambda l: abs(l["size"] - 64_000_000))
print(t["digest"], t["size"], sum(l["size"] for l in ls))
PY
)
  echo "层数=$(python3 -c "import json;print(len(json.load(open('$PROBE/manifest.json'))['layers']))") 压缩总量=$(echo "$TOTAL" | awk '{printf "%.2f GB", $1/1e9}')"
  echo "测速层=${DG:0:19} 大小=$(echo "$SIZE" | awk '{printf "%.1f MB", $1/1e6}')"

  echo
  echo "== 2. 限时测速（60 秒）=="
  curl -sL --max-time 60 ${TOK:+-H "Authorization: Bearer $TOK"} -o "$PROBE/layer.bin" \
    -w 'http=%{http_code} 已传=%{size_download} 速度=%{speed_download} 用时=%{time_total}\n' \
    "$BASE/blobs/$DG" | awk '{printf "%s ", $0} END{print ""}'
  GOT=$(wc -c < "$PROBE/layer.bin" 2>/dev/null || echo 0)
  SPEED=$(awk -v g="$GOT" 'BEGIN{printf "%.2f", g/60/1e6}')
  echo "60 秒实得 ${GOT} 字节 ≈ ${SPEED} MB/s"
  if awk -v g="$GOT" -v s="$SIZE" 'BEGIN{exit !(g >= s*0.5)}'; then
    echo "SPEED_OK"
  else
    echo "SPEED_TOO_SLOW：镜像站 60 秒内未取到测速层的一半，停止。"
    rm -rf "$PROBE"; exit 4
  fi
  rm -rf "$PROBE"

  echo
  echo "== 3. 全量下载并打包（走代理，镜像站）=="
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
  echo "### 完成：结果见 LOAD_OK / LOAD_FAILED / SPEED_TOO_SLOW / TAG_FAILED。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
