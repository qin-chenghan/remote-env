#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。184 速度(1.4MB/s) < 192(1.7MB/s)，停掉 184 下载与 192 的 pull watch，192 自己下完。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停 184 下载 + 192 pull watch；192 自己继续下"

  echo
  echo "===== 1. 停 192 的 pull_from_184 watch ====="
  pkill -f pull_from_184.sh 2>/dev/null && echo "已停" || echo "无 watch"
  sleep 1
  pgrep -af pull_from_184 | grep -v pgrep | head -2 || echo "确认无残留"

  echo
  echo "===== 2. 停 184 的下载与 watch（192→184 免密 ssh） ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 '
    pkill -f dl_ms_184.sh 2>/dev/null || true
    pkill -f watch_dl_184.sh 2>/dev/null || true
    sleep 1
    pkill -f "curl.*modelscope" 2>/dev/null || true
    sleep 1
    pgrep -af "dl_ms_184|watch_dl_184" | grep -v pgrep | head -3 || echo "184 已无下载/监控进程"
  ' 2>&1 | tail -4

  echo
  echo "===== 3. 192 自己的下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  s1=$(stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null || echo 0)
  sleep 10
  s2=$(stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null || echo 0)
  echo "size=$s2 / 9438580672 ($(( s2*100/9438580672 ))%)  speed=$(( (s2-s1)/10/1024 )) KB/s"
  pgrep -af dl_ms | grep -v pgrep | head -2 || echo "192 下载进程已结束"
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
