#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。用 cat_breakdown.py 对 192 128/128 做精确类别聚合；看 torch 2case 状态。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
AN=$D/analysis
IX=$D/vllmBench-final/1219-final-ixsys-base_20261217_183401/bs8_in128_out128/bs8_in128_out128.ixsys.ptrace
TB=$D/vllmBench-final/1219-final-torch-base_20261217_174757

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 精确 kernel 类别聚合 + torch 2case 状态"

  echo
  echo "===== 1. 192 128/128 类别聚合 ====="
  cp -f "$DIR/cat_breakdown.py" "$AN/cat_breakdown.py"
  python3 "$AN/cat_breakdown.py" "$IX" 2>&1

  echo
  echo "===== 2. torch 2case 状态 ====="
  tail -15 "$D/final_base_run.log" 2>/dev/null
  pgrep -af 'run_1219_torch2|vllmBench_lite_final|api_server|bench serve' | grep -v pgrep | head -5 || echo "无采集进程"
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  date '+%F %T'
  echo "--- torch 目录 ---"
  du -sh "$TB"/bs8_* 2>/dev/null
  ls "$TB"/bs8_*/trace/*.pt.trace.json* 2>/dev/null | head
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
