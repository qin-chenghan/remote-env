#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查 192 TP2 opt 是否完成，打印 summary + host report（T/S/H/G）。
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
  echo "### 只读：192 TP2 opt 结果"

  echo
  echo "===== 1. 进程 / 端口 ====="
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_opt_tp2|api_server' | grep -v pgrep | head -4" || echo "(无进程)"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"

  echo
  echo "===== 2. 结果目录 ====="
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do
    [ -d "$d" ] || continue
    echo "--- $(basename "$d") ---"
    echo "json: $(ls "$d"/bs8_*.json 2>/dev/null | wc -l)"
    ls "$d"/bs8_*.json 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '; echo
    echo "summary: $([ -f "$d/summary.csv" ] && echo yes || echo no)  host_report: $([ -f "$d/host_summary/report.txt" ] && echo yes || echo no)"
  done

  echo
  echo "===== 3. opt summary.csv ====="
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do [ -f "$d/summary.csv" ] && cat "$d/summary.csv"; done

  echo
  echo "===== 4. opt host_summary/report.txt ====="
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do [ -f "$d/host_summary/report.txt" ] && cat "$d/host_summary/report.txt"; done

  echo
  echo "===== 5. 运行日志尾部 ====="
  tail -12 "$D/tp2_opt_run.log" 2>/dev/null
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
