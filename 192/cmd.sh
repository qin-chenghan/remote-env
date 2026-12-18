#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查 192 TP2 链（base→opt）进度与结果。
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
  echo "### 只读：TP2 链进度"
  echo "--- chain log: 完成/开始 行 ---"
  grep -E "====|完成|全部完成|结束" "$D/tp2_chain_run.log" 2>/dev/null | tail -30
  echo "--- chain log 尾 15 行 ---"
  tail -15 "$D/tp2_chain_run.log" 2>/dev/null
  echo "--- 结果目录 ---"
  for d in "$D"/vllmBench-tp2/tp2-*; do
    [ -d "$d" ] || continue
    echo "$(basename "$d"): $(ls "$d"/bs8_*.json 2>/dev/null | wc -l) json, summary=$( [ -f "$d/summary.csv" ] && echo yes || echo no ), host_report=$( [ -f "$d/host_summary/report.txt" ] && echo yes || echo no )"
  done
  echo "--- 进程 ---"
  docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final_.*_tp2|api_server' | grep -v pgrep | head -4"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4
  echo "--- base summary.csv (若有) ---"
  for d in "$D"/vllmBench-tp2/tp2-base_*; do [ -f "$d/summary.csv" ] && { echo "== $(basename "$d")"; cat "$d/summary.csv"; }; done
  echo "--- opt summary.csv (若有) ---"
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do [ -f "$d/summary.csv" ] && { echo "== $(basename "$d")"; cat "$d/summary.csv"; }; done
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
