#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 ACS capability 偏移（setpci 用）与内核 disable_acs_redir 支持。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
K=$(uname -r)
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：ACS cap 偏移 + 内核 disable_acs_redir 支持"

  echo
  echo "===== 1. 所有相关端口 ACS cap 偏移 ====="
  for d in 81:00.0 82:00.0 82:04.0 82:1c.0 83:00.0 84:00.0 86:00.0 87:00.0 e1:00.0 e2:00.0 e2:04.0 e2:1c.0 e3:00.0 e4:00.0 e6:00.0 e7:00.0; do
    out=$(lspci -vvv -s $d 2>/dev/null)
    cap=$(echo "$out" | grep -i "Access Control Services" | head -1 | grep -oE '\[[0-9a-f]+\]')
    acs=$(echo "$out" | grep -iE "ACSCtl|AtnsCtl" | head -2 | tr '\n' ' ')
    echo "$d cap=$cap | $acs"
  done

  echo
  echo "===== 2. 内核符号：disable_acs / acs_redir ====="
  grep -iE "disable_acs|acs_redir|pci_acs" /boot/System.map-$K 2>/dev/null | head -20

  echo
  echo "===== 3. 内核源码/文档是否含 disable_acs_redir ====="
  ls /usr/src/kernels/$K/drivers/pci/pci.c 2>/dev/null || echo "无 kernel 源码"
  grep -rn "disable_acs_redir" /usr/src/kernels/$K 2>/dev/null | head -5
  echo "-- kernel-parameters 文档 --"
  find / -maxdepth 6 -name "kernel-parameters.txt*" 2>/dev/null | head -3

  echo
  echo "===== 4. 下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
