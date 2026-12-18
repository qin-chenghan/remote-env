#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 PCIe switch 是卡自带还是 CPU 侧：lspci -tv 树 + 桥的型号/slot 信息。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：PCIe switch 归属（卡自带 vs CPU 侧）"

  echo
  echo "===== 1. lspci -tv（GPU 子树） ====="
  lspci -tv 2>/dev/null | head -60

  echo
  echo "===== 2. 所有 PEX 桥的型号 + 物理槽位 ====="
  for d in $(lspci -D 2>/dev/null | awk '{print $1}' | while read b; do lspci -s $b -nn 2>/dev/null | grep -qE "1000:c010|1000:c030" && echo $b; done); do
    echo "-- $d --"
    lspci -s $d -nn 2>/dev/null
    lspci -s $d -vvv 2>/dev/null | grep -iE "Physical Slot|SltCap|SltSta|Bus: primary" | head -4
  done

  echo
  echo "===== 3. GPU 的物理槽位信息 ====="
  for d in 85:00.0 88:00.0 e5:00.0 e8:00.0; do
    echo "-- $d --"
    lspci -s $d -vvv 2>/dev/null | grep -iE "Physical Slot|SltCap|SltSta|Bus:" | head -4
  done

  echo
  echo "===== 4. /sys/bus/pci/slots ====="
  ls /sys/bus/pci/slots/ 2>/dev/null | head -20
  for s in /sys/bus/pci/slots/*; do [ -f "$s/address" ] && echo "$(basename $s): $(cat $s/address)"; done 2>/dev/null | head -20

  echo
  echo "===== 5. 下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
