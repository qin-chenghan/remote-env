#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。导出 192 opt 9case 数据（config/summary/host report/9 json）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
R=/home/qch/scripts/litehost_perf/vllmBench/1217-opt_20261217_121022

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：导出 192 opt 9case"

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
  echo "===== 4. 9 个 case json 摘要 ====="
  for f in "$R"/bs8_*.json; do
    echo "-- $(basename $f) --"
    cat "$f" 2>/dev/null
  done

  echo
  echo "===== 5. 文件清单 ====="
  ls -la "$R" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
