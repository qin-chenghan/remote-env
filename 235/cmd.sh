#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 opt 9 case 是否完成：进度日志、进程、结果 json、summary.csv。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
O=$P/vllmBench/opt_20261223_175948

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：opt 9 case 进度/完成检查"
  echo

  echo "===== 1. opt_run.log 尾部 ====="
  tail -15 $P/opt_run.log 2>/dev/null

  echo
  echo "===== 2. 进程 ====="
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'vllmBench_lite_opt|api_server' | grep -v grep | head -3" || echo "无进程（可能已结束）"

  echo
  echo "===== 3. 结果文件 ====="
  ls -lt $O/bs8_*.json 2>/dev/null | head -12
  echo "-- 完成 case 数 --"
  ls $O/bs8_*.json 2>/dev/null | wc -l

  echo
  echo "===== 4. summary.csv ====="
  if [ -f "$O/summary.csv" ]; then cat "$O/summary.csv"; else echo "尚未生成"; fi

  echo
  echo "===== 5. host_summary report（若已生成） ====="
  if [ -f "$O/host_summary/report.txt" ]; then grep -E '^FINAL' "$O/host_summary/report.txt" || tail -10 "$O/host_summary/report.txt"; else echo "尚未生成"; fi

  echo
  echo "### 完成：opt 进度检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
