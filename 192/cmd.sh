#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。取 192 base 完整 host report（T/S）+ opt 进度/summary。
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
  echo "### 只读：192 base host report T/S + opt 进度"

  echo
  echo "===== 1. 192 TP2 base host_summary/report.txt ====="
  cat "$D/vllmBench-tp2/tp2-base_20261218_175015/host_summary/report.txt" 2>/dev/null

  echo
  echo "===== 2. 192 TP2 opt 状态 ====="
  ls -d "$D"/vllmBench-tp2/tp2-opt_* 2>/dev/null
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do
    [ -d "$d" ] || continue
    echo "--- $(basename "$d") ---"
    ls "$d"/bs8_*.json 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '; echo
    [ -f "$d/summary.csv" ] && { echo "--- summary.csv ---"; cat "$d/summary.csv"; }
    [ -f "$d/host_summary/report.txt" ] && { echo "--- host report CASE/FINAL ---"; grep -E "CASE:|^FINAL|rank_mean|rank0|rank1" "$d/host_summary/report.txt" | head -80; }
  done
  echo "--- 进程/端口 ---"
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_opt_tp2|api_server' | grep -v pgrep | head -4" || echo "(无)"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  tail -5 "$D/tp2_opt_run.log" 2>/dev/null
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
