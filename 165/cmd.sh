#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。取 165 上次 perf 采集的原始 counter 值（被日志 tail 截掉了）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
R=/home/qch/perf165_128
{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 取 165 perf 原始结果（只读）"
  echo
  echo "== perf_stat.txt =="
  cat $R/perf_stat.txt 2>/dev/null
  echo
  echo "== hot.txt（前 20）=="
  head -22 $R/hot.txt 2>/dev/null
  echo
  echo "== bench.json 关键项 =="
  python3 -c "
import json
d=json.load(open('$R/bench.json'))
for k in ('completed','failed','duration','output_throughput','mean_ttft_ms','mean_tpot_ms'):
    print(f'{k} = {d.get(k)}')" 2>&1
  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
