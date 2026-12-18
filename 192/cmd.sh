#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。取 torch out2048 启动失败的 root cause（server log 1840-1950 行 + 找根因异常）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
SL=$D/vllmBench-final/1219-final-torch-base_20261217_174757/logs/server_bs8_in128_out2048.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：torch out2048 启动失败 root cause"

  echo
  echo "===== 1. 根因异常行（grep Exception/Error/raise） ====="
  grep -anE "Exception|Error|raise |RuntimeError|CUDA error|iluvatar|out of memory|OOM" "$SL" 2>/dev/null | head -40

  echo
  echo "===== 2. server log 1700-1900 行 ====="
  sed -n '1700,1900p' "$SL" 2>/dev/null | cut -c1-220

  echo
  echo "===== 3. worker 日志里最早报错（按 pid） ====="
  grep -anE "Worker_TP[0-9]|worker.*error|died|killed" "$SL" 2>/dev/null | head -20
  echo "--- 当前状态 ---"
  pgrep -af 'run_1219|vllmBench_lite_final|api_server|monitor_1219' | grep -v pgrep | head -5 || echo "无采集进程"
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
