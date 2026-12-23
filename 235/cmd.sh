#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 base 9 case 进度与中间结果。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
P=$H/scripts/litehost_perf
R=$P/vllmBench/base_20261223_153304

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：base 9 case 进度"
  echo

  echo "===== 1. base_run.log 尾部 ====="
  tail -12 $P/base_run.log 2>/dev/null

  echo
  echo "===== 2. 进程 ====="
  pgrep -af "vllmBench_lite_base|api_server" | head -3 || echo "无进程（可能已结束）"

  echo
  echo "===== 3. 结果文件 ====="
  ls -lt $R/bs8_*.json 2>/dev/null | head -12
  echo "-- 完成 case 数 --"
  ls $R/bs8_*.json 2>/dev/null | wc -l

  echo
  echo "===== 4. summary.csv（若已生成） ====="
  [ -f "$R/summary.csv" ] && cat "$R/summary.csv" || echo "尚未生成"

  echo
  echo "### 完成：进度检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
