#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。抓完整 help + 解包看安装脚本的非交互参数（不执行安装，避免交互卡住）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

RUN=/home/qch/env/corex-driver-linux64-5.0.0_x86_64.run
EXT=/tmp/cx-drv-ext

{
  echo "### server: $SERVER host=$(hostname) kernel=$(uname -r)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：抓 help + 解包看非交互参数"

  echo
  echo "===== 1. 完整 help（全部）====="
  bash "$RUN" --help 2>&1 | tail -80

  echo
  echo "===== 2. noexec 解包 ====="
  rm -rf "$EXT"; mkdir -p "$EXT"
  bash "$RUN" --noexec --target "$EXT" 2>&1 | tail -5
  echo "-- 解包结构 --"; ls -la "$EXT" 2>/dev/null

  echo
  echo "===== 3. 安装脚本里的非交互/关键参数 grep ====="
  IS=$(ls "$EXT"/*installer* 2>/dev/null | head -1); echo "installer=$IS"
  grep -nE 'silent|noninteractive|non-interactive|accept|--install|unattended|auto|yes|y/n|read ' "$IS" 2>/dev/null | head -40

  echo
  echo "===== 4. dkms 相关流程提示 ====="
  grep -nE 'dkms|kernel-source|make |insmod|modprobe' "$IS" 2>/dev/null | head -20
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
