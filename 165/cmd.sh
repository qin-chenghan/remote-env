#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（仅新增一个镜像）**。
#   Docker 守护进程的代理（141.1.57.75:3129）当前连不上 quay.io，而
#   /home/qch/env/set_proxy.sh 的代理是通的。这里在命令行里走该代理，
#   用 python3 按 OCI 清单逐层下载、校验 sha256、打包成 docker 可导入的 tar，
#   再 docker load。不改 Docker 配置、不重启守护进程、不碰任何现有容器。
#   落盘位置：/home/qch/images/（/home 分区剩 932G）。压缩传输量约 6.9GB。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

IMAGE="${IMAGE:-quay.io/ascend/vllm-ascend:v0.23.0-openeuler}"
NAME="${IMAGE##*:}"
IMGDIR="${IMGDIR:-/home/qch/images}"
TAR="$IMGDIR/vllm-ascend-${NAME}.tar"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 通过代理下载并导入 ${IMAGE}（写入，仅新增镜像）"

  echo
  echo "== 0. 前置 =="
  df -h /home | tail -1
  mkdir -p "$IMGDIR"
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -x "$IMAGE" && { echo "镜像已存在，无需导入"; exit 0; }

  echo
  echo "== 1. 下载并打包（走 set_proxy.sh 代理）=="
  (
    set +x
    # shellcheck disable=SC1090
    source /home/qch/env/set_proxy.sh
    echo "proxy vars: $(env | grep -iE '^(http|https)_proxy=' | sed -E 's#(://)[^@/]*@#\1<cred>@#' | cut -d= -f1 | tr '\n' ' ')"
    # 代理返回自签名证书；层数据仍逐个按 sha256 校验。
    PULL_INSECURE_PROXY=1 python3 "$DIR/pmu/image_pull.py" --image "$IMAGE" --out "$TAR" --arch arm64
  )
  rc=$?
  echo "download rc=$rc"
  [ -s "$TAR" ] || { echo "TAR_MISSING $TAR"; exit 1; }
  ls -la "$TAR"

  echo
  echo "== 2. 导入 Docker =="
  docker load -i "$TAR" && echo "LOAD_OK $IMAGE" || { echo "LOAD_FAILED"; exit 1; }

  echo
  echo "== 3. 核对 =="
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.ID}}' | grep -x "$IMAGE*" || docker images | grep "$NAME"
  echo "-- 镜像内的 vLLM / vllm-ascend / torch 版本 --"
  docker run --rm --entrypoint python3 "$IMAGE" -c "
import importlib.metadata as md
for n in ('vllm','vllm-ascend','torch','torch-npu','transformers'):
    try: print(f'{n:14s}', md.version(n))
    except Exception: print(f'{n:14s} MISSING')
import sys; print('python', sys.version.split()[0])
" 2>&1 | head -10
  echo "-- 根分区未受影响 --"
  df -h / | tail -1

  echo
  echo "== 4. 清理中间文件（仅保留镜像）=="
  rm -rf "$TAR" "$IMGDIR/vllm-ascend-${NAME}.tar.blobs" && echo "removed tar and blobs"
  du -sh "$IMGDIR" 2>/dev/null

  echo
  echo "### 完成：镜像导入结果见 LOAD_OK / LOAD_FAILED。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
