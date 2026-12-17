#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。取回 203 base 9case 数据（summary.csv + host report），填进本地数据文档。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：取回 203 base 9case 数据"

  echo
  echo "===== 1. 找 203 base 9case 目录 ====="
  ls -d /home/qch/scripts/litehost_perf/vllmBench-final/*/ 2>/dev/null
  ls -d /home/qch/scripts/litehost_perf/vllmBench-final/*base*/ 2>/dev/null | head

  echo
  echo "===== 2. 逐个 base 目录：config / summary / host report ====="
  for R in $(ls -d /home/qch/scripts/litehost_perf/vllmBench-final/*base*/ 2>/dev/null); do
    echo "########## $R ##########"
    echo "--- config.txt ---"
    cat "$R/config.txt" 2>/dev/null
    echo "--- summary.csv ---"
    cat "$R/summary.csv" 2>/dev/null
    echo "--- host_summary/report.txt ---"
    cat "$R/host_summary/report.txt" 2>/dev/null
    echo "--- 文件数 ---"
    ls "$R"/bs8_*.json 2>/dev/null | wc -l
  done

  echo
  echo "===== 3. 若上面为空，全盘找 base 目录 ====="
  find /home/qch -maxdepth 5 -type d -iname '*base*' 2>/dev/null | grep -iE 'vllmBench|litehost|1215' | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
