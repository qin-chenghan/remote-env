#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(部署脚本，不启动)**。部署 vllmBench_lite_opt.sh 到 192，dry-run 验证。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署 vllmBench_lite_opt.sh（不启动）"

  echo
  echo "===== 1. 部署脚本 ====="
  ls -l "$DIR/vllmBench_lite_opt.sh" 2>&1
  cp -f "$DIR/vllmBench_lite_opt.sh" "$D/vllmBench_lite_opt.sh"
  chmod +x "$D/vllmBench_lite_opt.sh"
  ls -l "$D/vllmBench_lite_opt.sh"
  bash -n "$D/vllmBench_lite_opt.sh" && echo "syntax OK"

  echo
  echo "===== 2. 依赖路径检查 ====="
  for p in \
    /opt/corex311-cpython-vllm/bin/python3 \
    /home/qch/plugins/prefill_fuse/vllm_prefill_fuse/__init__.py \
    /home/qch/plugins/qkkv/vllm_qkkv_fuse/__init__.py \
    /home/qch/plugins/qkkv/vllm_qkkv_fuse/kernel.py \
    /home/qch/plugins/hugetext/runtime/hugetext.py \
    /home/qch/plugins/hugetext/runtime/sitecustomize.py \
    /home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6 \
    "$D/liblitehost.so" "$D/lhctl.py"; do
    [ -e "$p" ] && echo "OK   $p" || echo "MISS $p"
  done
  echo "-- hugetext runtime 内容 --"; ls "$D/../plugins/hugetext/runtime" 2>/dev/null || ls /home/qch/plugins/hugetext/runtime 2>/dev/null
  echo "-- sitecustomize.py 内容 --"; cat /home/qch/plugins/hugetext/runtime/sitecustomize.py 2>/dev/null
  echo "-- ext_build 目录 --"; mkdir -p /home/qch/plugins/ext_build && ls -ld /home/qch/plugins/ext_build

  echo
  echo "===== 3. dry-run（HOST_DRY_RUN=1，不启动）====="
  docker exec "$CT" bash -lc "cd $D && HOST_DRY_RUN=1 TEST_ID=opt-dryrun bash ./vllmBench_lite_opt.sh" 2>&1 | tail -20
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
