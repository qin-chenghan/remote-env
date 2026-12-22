#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只更新 run_cpu_moe_v41.sh 并重跑 CHECK_ONLY（构建已完成，不重建）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 更新 run_cpu_moe_v41.sh 并重跑 CHECK_ONLY"
  echo

  echo "== 1. 更新脚本 =="
  cp -f "$SRC/run_cpu_moe_v41.sh" "$WORK/run_cpu_moe_v41.sh"
  chmod +x "$WORK/run_cpu_moe_v41.sh"
  grep -n "CpuMoeConfig(" "$WORK/run_cpu_moe_v41.sh"

  echo
  echo "== 2. CHECK_ONLY 自检 =="
  timeout 180 docker exec cpu_moe bash -lc 'CPU_MOE_CHECK_ONLY=1 bash /home/qch/moe-offload/run_cpu_moe_v41.sh' 2>&1 | tail -60
  echo "check_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：CHECK_ONLY 重跑"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
