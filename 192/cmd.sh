#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查看 2case 采集进度（日志/进程/目录/监控）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：2case 采集进度"

  echo
  echo "===== 1. final_base_run.log 尾部 ====="
  tail -30 "$D/final_base_run.log" 2>/dev/null

  echo
  echo "===== 2. 进程 ====="
  pgrep -af 'run_1219_2case|vllmBench_lite_final|run_1219_base|run_1219_torch_remain|api_server|bench serve|/usr/local/corex/bin/ixsys' | grep -v pgrep | head -8 || echo "无采集进程"

  echo
  echo "===== 3. 结果目录 ====="
  du -sh "$D"/vllmBench-final/1219-final-* 2>/dev/null
  for d in "$D"/vllmBench-final/1219-final-*/bs8_*; do
    [ -d "$d" ] || continue
    echo "-- $(basename "$d") : $(du -sh "$d" 2>/dev/null | cut -f1) --"
    ls "$d" 2>/dev/null | head -8
  done

  echo
  echo "===== 4. monitor 尾部 ====="
  tail -6 "$D/monitor_1219.log" 2>/dev/null
  echo "--- now ---"
  date '+%F %T'
  df -h /home | tail -1
  free -g | head -2
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
