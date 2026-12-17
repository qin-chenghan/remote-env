#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。导出 192 base 9case 的 summary.csv 与 host report。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
R=/home/qch/scripts/litehost_perf/vllmBench/1216-base_20261216_171408

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：导出 192 base 9case 数据"

  echo
  echo "===== 1. config.txt ====="
  cat "$R/config.txt" 2>/dev/null

  echo
  echo "===== 2. summary.csv ====="
  cat "$R/summary.csv" 2>/dev/null

  echo
  echo "===== 3. host_summary/report.txt ====="
  cat "$R/host_summary/report.txt" 2>/dev/null

  echo
  echo "===== 4. 目录文件清单 ====="
  ls -la "$R" 2>/dev/null | head -30
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
