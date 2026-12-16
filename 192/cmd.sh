#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192->184 搬迁进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H184=141.61.11.184
DST=/home/models/141.61.11.192.bak
LOG=/tmp/mv_models_192to184.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：搬迁进度"

  echo
  echo "===== 1. 进程状态 ====="
  pgrep -af 'scp .*Qwen3' | head
  echo "-- bash 编排进程还在? --"; pgrep -af 'mv_models\|Qwen3-32B' | grep -v grep | head

  echo
  echo "===== 2. 日志（最近 15 行）====="
  tail -15 "$LOG" 2>/dev/null | grep -vE 'urllib3|warnings.warn'

  echo
  echo "===== 3. 192 源与盘（搬走会释放）====="
  df -h /home | tail -1

  echo
  echo "===== 4. 184 已到大小 ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@$H184 "du -sh $DST/Qwen3-* 2>/dev/null; df -h /home | tail -1" 2>/dev/null | grep -vE 'Authorized|urllib3|warnings.warn'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
