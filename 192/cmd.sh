#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。重部署监控脚本（按 mtime 选活跃目录），重启监控；打印进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
MON=$D/monitor_1219_base.sh
MONLOG=$D/monitor_1219.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重部署监控(按mtime选活跃目录)+重启"

  echo
  echo "===== 1. 重启监控 ====="
  pkill -f 'monitor_1219_base.sh' 2>/dev/null && sleep 1 && echo "旧监控已停" || echo "无旧监控"
  cp -f "$DIR/monitor_1219_base.sh" "$MON"; chmod +x "$MON"
  bash -n "$MON" && echo "syntax OK"
  setsid nohup bash "$MON" >/dev/null 2>&1 < /dev/null &
  sleep 3
  echo "新监控: $(pgrep -af monitor_1219_base.sh | grep -v pgrep | head -2)"
  echo "--- 立刻采一行 ---"
  MON_ONCE=1 bash "$MON"
  tail -1 "$MONLOG"

  echo
  echo "===== 2. 当前采集进度 ====="
  tail -12 "$D/final_base_run.log" 2>/dev/null
  pgrep -af 'run_1219_base|run_1219_torch_remain|vllmBench_lite_final|api_server' | grep -v pgrep | head -6 || echo "无采集进程"
  echo "--- 结果目录 ---"
  du -sh "$D"/vllmBench-final/1219-final-* 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
