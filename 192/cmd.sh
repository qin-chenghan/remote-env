#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 192 4 卡路径上的 PCI 桥厂商/类型（是否有 PCIe switch）与 ACS。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 PCI 桥厂商/类型/ACS"

  echo
  echo "===== 1. 4 卡父链上每个设备的 lspci -nn ====="
  for b in 85:00.0 88:00.0 e5:00.0 e8:00.0; do
    echo "== $b =="
    readlink -f /sys/bus/pci/devices/0000:$b | tr "/" "\n" | grep -E "^0000:" | while read d; do
      lspci -s ${d#0000:} -nn 2>/dev/null | sed 's/^/   /'
    done
  done

  echo
  echo "===== 2. 所有 PCI bridge 列表（厂商） ====="
  lspci -nn 2>/dev/null | grep -iE "PCI bridge" | head -40

  echo
  echo "===== 3. 桥的 ACS / ACSCtl ====="
  for d in 81:00.0 82:00.0 83:00.0 84:00.0 e1:00.0 e2:00.0 e3:00.0 e4:00.0; do
    echo "-- $d --"
    lspci -vvv -s $d 2>/dev/null | grep -iE "ACSCtl|AtnsCtl|LnkSta:" | head -4
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
