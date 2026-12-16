#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读/连通性**。验证 192→184 免密；列 /home/models 下 Qwen3-32B / Qwen3-8B 确切路径与大小；确认184目标目录。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H184=141.61.11.184
DST=/home/models/141.61.11.192.bak

{
  echo "### server: $SERVER host=$(hostname) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 验证免密 + 列待搬模型"

  echo
  echo "===== 1. 免密验证 192->184 ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new root@$H184 'echo "免密OK $(whoami)@$(hostname)"' 2>&1 | head -3

  echo
  echo "===== 2. 192 /home/models 全览 ====="
  ls -la /home/models 2>/dev/null | head -30

  echo
  echo "===== 3. 精确匹配 Qwen3-32B / Qwen3-8B ====="
  for pat in 'Qwen3-32B' 'Qwen3-8B*' 'Qwen3*32B*' 'Qwen3*8B*'; do
    echo "-- 匹配 $pat --"
    ls -d /home/models/*${pat}* 2>/dev/null
  done

  echo
  echo "===== 4. 这两个模型的真实大小 ====="
  for p in /home/models/*Qwen3-32B* /home/models/*Qwen3-8B*; do
    [ -e "$p" ] || continue
    echo "-- $p --"; du -sh "$p" 2>/dev/null; ls "$p" 2>/dev/null | head -5
  done

  echo
  echo "===== 5. rsync 是否可用（优先用它断点续传）====="
  command -v rsync 2>/dev/null || echo "192 无 rsync"

  echo
  echo "===== 6. 184 目标目录 $DST ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@$H184 "ls -ld $DST 2>/dev/null; df -h /home | tail -1; command -v rsync >/dev/null && echo '184 有 rsync' || echo '184 无 rsync'" 2>&1 | head -6

  echo
  echo "===== 7. 192 /home/models 所在盘余量 ====="
  df -h /home/models 2>/dev/null | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
