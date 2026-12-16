#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读/连通性**。验证 192→184 免密，探 /home/models 与 184 目标盘。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H184=141.61.11.184

{
  echo "### server: $SERVER host=$(hostname) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 验证 192->184 免密 + 探模型目录"

  echo
  echo "===== 1. 免密验证 ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new root@$H184 'echo "免密OK $(whoami)@$(hostname) $(uname -m)"' 2>&1 | head -5

  echo
  echo "===== 2. 192 /home/models 现状（源）====="
  ls -la /home/models 2>/dev/null | head -20
  echo "-- 各模型目录大小 --"
  du -sh /home/models/* 2>/dev/null | sort -h | tail -20
  echo "-- /home/models 总大小 + 所在盘余量 --"
  df -h /home/models 2>/dev/null | tail -1

  echo
  echo "===== 3. 184 目标盘余量（远端）====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@$H184 'df -h / /home 2>/dev/null | grep -vE "^tmpfs"; echo "-- 已有 models 目录? --"; ls -ld /home/qch/models /home/models 2>/dev/null' 2>&1 | head -10
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
