#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。部署并后台启动 192 采集监控脚本(monitor_1219_base.sh)，打印当前状态。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
MON=$D/monitor_1219_base.sh
MONLOG=$D/monitor_1219.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署+后台启动监控脚本"

  echo
  echo "===== 1. 部署监控脚本 ====="
  cp -f "$DIR/monitor_1219_base.sh" "$MON"
  chmod +x "$MON"
  bash -n "$MON" && echo "syntax OK: $MON"

  echo
  echo "===== 2. 启动监控（若未运行） ====="
  if pgrep -f 'monitor_1219_base.sh' >/dev/null 2>&1; then
    echo "监控已在运行: $(pgrep -af 'monitor_1219_base.sh' | grep -v pgrep | head -2)"
  else
    setsid nohup bash "$MON" >/dev/null 2>&1 < /dev/null &
    sleep 3
    echo "已启动: $(pgrep -af 'monitor_1219_base.sh' | grep -v pgrep | head -2)"
  fi

  echo
  echo "===== 3. 当前状态 ====="
  tail -10 "$MONLOG" 2>/dev/null || echo "monitor 日志暂无"
  echo "--- base_run.log 尾部 ---"
  tail -12 "$D/final_base_run.log" 2>/dev/null
  echo "--- 采集进程 ---"
  pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | grep -v pgrep | head -4 || echo "无采集进程"
  echo "--- 结果目录 ---"
  ls -d "$D"/vllmBench-final/1219-final-* 2>/dev/null
  du -sh "$D"/vllmBench-final/1219-final-* 2>/dev/null
  df -h /home | tail -1

  echo
  echo "===== 4. 查询方式 ====="
  echo "监控日志: tail -f $MONLOG"
  echo "采集日志: tail -f $D/final_base_run.log"
  echo "停止监控: pkill -f monitor_1219_base.sh"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
