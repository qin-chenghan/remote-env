#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。确认 base 数据完好 + opt 9 case 进度。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：base 数据确认 + opt 进度"
  echo

  echo "===== 1. vllmBench 目录 ====="
  ls -la $P/vllmBench/ 2>/dev/null

  echo
  echo "===== 2. base 数据完整性 ====="
  B=$P/vllmBench/base_20261223_153304
  ls -la $B/ 2>/dev/null | head -20
  echo "-- base json 数 / summary 行数 --"
  ls $B/bs8_*.json 2>/dev/null | wc -l
  wc -l $B/summary.csv 2>/dev/null
  wc -l $B/host_summary/report.txt 2>/dev/null
  ls $B/litehost/ 2>/dev/null | wc -l

  echo
  echo "===== 3. opt 进度 ====="
  tail -6 $P/opt_run.log 2>/dev/null
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'vllmBench_lite_opt|api_server' | grep -v grep | head -3"
  O=$(ls -dt $P/vllmBench/opt_* 2>/dev/null | head -1)
  echo "opt dir=$O"
  ls $O/bs8_*.json 2>/dev/null | wc -l

  echo
  echo "### 完成：base 确认 + opt 进度"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
