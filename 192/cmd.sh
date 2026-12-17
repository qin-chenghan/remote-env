#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认采集是否在跑（进程/GPU占用/日志尾部/监控尾部）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：采集是否在跑 + GPU 占用"

  echo
  echo "===== 1. 采集/监控进程 ====="
  pgrep -af 'run_1219_base|run_1219_torch_remain|vllmBench_lite_final|api_server|ixsys|monitor_1219' | grep -v pgrep | head -12 || echo "无相关进程"

  echo
  echo "===== 2. GPU 计算进程/显存（ixsmi） ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-compute-apps=pid,process_name,used_memory --format=csv 2>&1 | head -12
  echo "--- memory ---"
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -6

  echo
  echo "===== 3. final_base_run.log 尾部 ====="
  tail -25 "$D/final_base_run.log" 2>/dev/null

  echo
  echo "===== 4. monitor 尾部 ====="
  tail -6 "$D/monitor_1219.log" 2>/dev/null
  echo "--- 当前时间 ---"
  date '+%F %T'

  echo
  echo "===== 5. 结果目录 ====="
  du -sh "$D"/vllmBench-final/1219-final-* 2>/dev/null
  ls -la "$D"/vllmBench-final/1219-final-ixsys-base_*/ 2>/dev/null | head -20
  df -h /home | tail -1
  free -g | head -2
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
