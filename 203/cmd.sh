#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。不依赖驱动，用 sysfs/lspci 查 203 4 卡 PCI 路径与 root complex 归属。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 4 卡 PCI 路径/root（sysfs，不依赖驱动）"

  echo
  echo "===== 1. 4 卡 sysfs 路径（看 root complex） ====="
  for b in 0000:10:00.0 0000:13:00.0 0000:19:00.0 0000:1c:00.0; do
    echo "$b: $(readlink -f /sys/bus/pci/devices/$b 2>/dev/null | sed 's|/sys/devices/||')"
    echo "    numa=$(cat /sys/bus/pci/devices/$b/numa_node 2>/dev/null) link=$(cat /sys/bus/pci/devices/$b/current_link_speed 2>/dev/null) x$(cat /sys/bus/pci/devices/$b/current_link_width 2>/dev/null)"
  done

  echo
  echo "===== 2. lspci 桥/root 结构（GPU 周边） ====="
  lspci 2>/dev/null | grep -iE "1e3e|PCI bridge|Root" | head -40

  echo
  echo "===== 3. 每卡到根的父链上 host bridge 数 ====="
  for b in 0000:10:00.0 0000:13:00.0 0000:19:00.0 0000:1c:00.0; do
    p=$(readlink -f /sys/bus/pci/devices/$b 2>/dev/null)
    echo "-- $b --"
    echo "$p" | tr '/' '\n' | grep -E "^0000:" | head -12
  done

  echo
  echo "===== 4. 驱动/卡可见性 ====="
  lsmod 2>/dev/null | grep -i iluvatar || echo "iluvatar 模块未加载"
  ls /dev/iluvatar* 2>/dev/null || echo "无 /dev/iluvatar*"
  cat /sys/module/iluvatar/parameters/itr_p2p_disable_link_port 2>/dev/null
  cat /sys/module/iluvatar/parameters/itr_p2p_disable_switch_port 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
