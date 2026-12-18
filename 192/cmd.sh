#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。看正在跑的 torch out2048 状态（进程/内存/日志尾/GPU）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
TB=$D/vllmBench-final/1219-final-torch-base_20261217_174757

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：torch 2case 重跑状态"

  echo
  echo "===== 1. 进程 ====="
  pgrep -af 'run_1219_torch2|vllmBench_lite_final|api_server|bench serve' | grep -v pgrep | head -6 || echo "无采集进程"

  echo
  echo "===== 2. 日志尾 ====="
  tail -15 "$D/final_base_run.log" 2>/dev/null

  echo
  echo "===== 3. 监控尾 ====="
  tail -4 "$D/monitor_1219.log" 2>/dev/null
  date '+%F %T'
  free -g | head -2
  dmesg 2>/dev/null | grep -i "out of memory" | tail -2

  echo
  echo "===== 4. out2048 目录 ====="
  ls -la "$TB/bs8_in128_out2048" 2>/dev/null
  ls -la "$TB/bs8_in128_out2048/trace" 2>/dev/null | head
  du -sh "$TB"/bs8_* 2>/dev/null
  echo "--- server log 尾部 ---"
  tail -8 "$TB/logs/server_bs8_in128_out2048.log" 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
