#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。更新 base 脚本（MODEL_PATH 硬设）+ dry-run 复核；并接收 x86 liblitehost.so（若已 scp 到 /home/qch/env）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：更新 base 脚本(MODEL_PATH 硬设) + 装 x86 liblitehost.so"

  echo
  echo "===== 1. 部署更新后的 base 脚本 ====="
  cp -f "$DIR/vllmBench_lite_base.sh" "$D/vllmBench_lite_base.sh"
  chmod +x "$D/vllmBench_lite_base.sh"
  grep -nE '^MODEL_PATH=' "$D/vllmBench_lite_base.sh"
  echo "-- 确认无优化点字样 --"
  grep -nE 'HOST_PATH|MIMALLOC|PLUGINS|VLLM_HOST_OPT|VLLM_PREFILL_FUSE|VLLM_FUSE_|HUGE_ROOT|HUGE_LIBS|hugetext' "$D/vllmBench_lite_base.sh" || echo "无优化点字样（干净）"

  echo
  echo "===== 2. 计划：x86 liblitehost.so 是否已到 ====="
  ls -l /home/qch/env/liblitehost.so 2>/dev/null && file /home/qch/env/liblitehost.so 2>/dev/null || echo "还没收到 /home/qch/env/liblitehost.so（等你从 203 scp）"
  echo "-- 当前 $D/liblitehost.so 架构 --"
  file "$D/liblitehost.so" 2>/dev/null

  echo
  echo "===== 3. dry-run base 脚本（容器内）====="
  docker exec corex5-py311 bash -lc "cd $D && HOST_DRY_RUN=1 TEST_ID=dryrun_base2 bash ./vllmBench_lite_base.sh" 2>&1 | tail -8
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
