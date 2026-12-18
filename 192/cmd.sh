#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。准备加 pci=disable_acs_redir 的前置：列全 switch 端口/根口 + 确认 grubby 用法与当前 cmdline。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：disable_acs_redir 前置检查"

  echo
  echo "===== 1. 全部带 ACS capability 的端口 ====="
  for d in $(lspci -D 2>/dev/null | awk '{print $1}' | grep -E "^0000:(8|e)" ); do
    short=${d#0000:}
    cap=$(lspci -vvv -s "$d" 2>/dev/null | grep -i "Access Control Services" | head -1 | grep -oE '\[[0-9a-f]+\]')
    acs=$(lspci -vvv -s "$d" 2>/dev/null | grep -iE "ACSCtl:" | head -1 | sed 's/^[[:space:]]*//')
    [ -n "$cap" ] && echo "$short cap=$cap | $acs"
  done

  echo
  echo "===== 2. 当前启动内核与 cmdline ====="
  uname -r
  cat /proc/cmdline
  echo "--- grubby 默认内核 ---"
  grubby --default-kernel 2>/dev/null
  grubby --info=ALL 2>/dev/null | grep -E "^(index|kernel|args)=" | head -12

  echo
  echo "===== 3. 下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
  pgrep -af dl_ms | grep -v pgrep | head -2 || echo "下载已结束"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
