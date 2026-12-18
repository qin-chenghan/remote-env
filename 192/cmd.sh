#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。192 运行状态：进程/GPU/端口/采集进度/torch out2048 退出原因。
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
  echo "### 只读：192 运行状态 + torch out2048 退出原因"

  echo
  echo "===== 1. 进程 / 端口 / GPU ====="
  pgrep -af 'run_1219|vllmBench_lite_final|api_server|bench serve|ixsys|monitor_1219' | grep -v pgrep | head -8 || echo "无采集进程"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4
  echo "--- monitor ---"
  tail -4 "$D/monitor_1219.log" 2>/dev/null
  date '+%F %T'
  free -g | head -2

  echo
  echo "===== 2. 采集日志尾 ====="
  tail -10 "$D/final_base_run.log" 2>/dev/null

  echo
  echo "===== 3. torch out2048 退出原因（server log 尾 + error） ====="
  SL=$TB/logs/server_bs8_in128_out2048.log
  ls -la "$SL" 2>/dev/null
  grep -anE "ERROR|Error|Traceback|Killed|Out of memory|oom|RuntimeError|Profiler|address already in use|CUDA" "$SL" 2>/dev/null | tail -25
  echo "--- tail 20 ---"
  tail -20 "$SL" 2>/dev/null
  echo "--- dmesg oom ---"
  dmesg 2>/dev/null | grep -iE "out of memory|oom" | tail -3
  echo "--- 目录 ---"
  du -sh "$TB"/bs8_* 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
