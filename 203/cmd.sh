#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 203（海光 x86）GPU PCIe 拓扑与 P2P 参数，确认是否与 32 一致（PXB）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 GPU PCIe 拓扑 / P2P / 参数"

  echo
  echo "===== 1. ixsmi topo -m ====="
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi topo -m 2>&1 | head -16
  echo "--- ixsmi 卡列表 ---"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi -L 2>&1 | head -8

  echo
  echo "===== 2. GPU PCI 路径 ====="
  for b in $(ls /sys/bus/pci/devices/ | while read d; do c=$(cat /sys/bus/pci/devices/$d/vendor 2>/dev/null); [ "$c" = 0x1e3e ] && echo "$d"; done); do
    echo "$b: $(readlink -f /sys/bus/pci/devices/$b | sed 's|/sys/devices/||')"
  done

  echo
  echo "===== 3. iluvatar 参数 / cmdline / IOMMU ====="
  for f in itr_p2p_disable_link_port itr_p2p_disable_switch_port itr_multi_compute_engine; do
    printf "%s=%s\n" "$f" "$(cat /sys/module/iluvatar/parameters/$f 2>/dev/null)"
  done
  cat /proc/cmdline
  dmesg 2>/dev/null | grep -iE "iommu|amd-vi" | head -5
  echo "--- LnkSta ---"
  for b in $(ls /sys/bus/pci/devices/ | while read d; do c=$(cat /sys/bus/pci/devices/$d/vendor 2>/dev/null); [ "$c" = 0x1e3e ] && echo "$d"; done); do
    echo "$b: $(cat /sys/bus/pci/devices/$b/current_link_speed 2>/dev/null) x$(cat /sys/bus/pci/devices/$b/current_link_width 2>/dev/null)"
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
