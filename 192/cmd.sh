#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 TP2 链进度。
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
  echo "--- chain log tail ---"
  tail -15 "$D/tp2_chain_run.log" 2>/dev/null
  echo "--- 结果 json ---"
  for d in "$D"/vllmBench-tp2/tp2-*; do
    [ -d "$d" ] || continue
    echo "$(basename "$d"): $(ls "$d"/*.json 2>/dev/null | wc -l) json"
    ls "$d"/*.json 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '; echo
  done
  echo "--- 进程 ---"
  docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final_.*_tp2' | grep -v pgrep | head -3"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
