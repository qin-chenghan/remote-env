#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。235 PCIe 拓扑 / 桥厂商 / ACS / 4 卡 NUMA 归属 / 内核 cmdline / IOMMU。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### arch:   $(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 PCIe 拓扑 / ACS / NUMA"
  echo

  echo "===== 1. CPU/NUMA 拓扑摘要 ====="
  lscpu | grep -E "Model name|Socket|Core\(s\)|Thread|NUMA|L3|CPU\(s\):|On-line" | head -15
  echo "-- NUMA 节点 CPU 列表 --"
  for n in 0 1 2 3; do echo "node$n: $(cat /sys/devices/system/node/node$n/cpulist 2>/dev/null)"; done
  echo "-- node 距离 --"
  numactl --hardware 2>/dev/null | sed -n '/node distances/,$p'

  echo
  echo "===== 2. 内核 cmdline / IOMMU ====="
  cat /proc/cmdline
  echo "-- iommu --"
  dmesg 2>/dev/null | grep -iE "iommu|DMAR|SMMU|acs" | head -10
  ls /sys/class/iommu 2>/dev/null | head
  echo "iommu_groups=$(ls /sys/kernel/iommu_groups 2>/dev/null | wc -l)"

  echo
  echo "===== 3. 4 张卡（Iluvatar）及父链 ====="
  echo "-- GPU PCI 地址 --"
  lspci -nn | grep -iE "iluvatar|1e3e|accelerator|Processing" | head -10
  echo "-- lspci -tv（完整树）--"
  lspci -tv 2>/dev/null | head -80

  echo
  echo "===== 4. 每张卡父链 + 桥类型 + ACS ====="
  for bdf in $(lspci -Dnn | grep -iE "1e3e|iluvatar|Processing accelerator" | awk '{print $1}'); do
    echo "== GPU $bdf =="
    echo "  numa_node=$(cat /sys/bus/pci/devices/$bdf/numa_node 2>/dev/null)"
    echo "  local_cpulist=$(cat /sys/bus/pci/devices/$bdf/local_cpulist 2>/dev/null | head -c 120)"
    p=$(lspci -D -s "$bdf" 2>/dev/null | awk '{print $1}')
    d="$bdf"
    for i in 1 2 3 4 5 6; do
      parent=$(basename "$(readlink -f /sys/bus/pci/devices/$d 2>/dev/null)" 2>/dev/null)
      par=$(cat /sys/bus/pci/devices/$d/../.. 2>/dev/null)
      pd=$(lspci -D -s "$d" 2>/dev/null | head -1)
      echo "  $d : $(lspci -nn -s "$d" 2>/dev/null | cut -d' ' -f2- | cut -c1-90)"
      acs=$(lspci -vvv -s "$d" 2>/dev/null | grep -A1 -iE "Access Control Services|ACSCtl" | head -2)
      [ -n "$acs" ] && echo "$acs" | sed 's/^/      /'
      echo "      numa_node=$(cat /sys/bus/pci/devices/$d/numa_node 2>/dev/null)  link=$(lspci -vv -s "$d" 2>/dev/null | grep -E 'LnkSta:' | head -1 | sed 's/.*LnkSta:\t*//' | cut -c1-40)"
      d=$(basename "$(dirname "$(readlink -f /sys/bus/pci/devices/$d)" 2>/dev/null)" 2>/dev/null)
      [ -z "$d" ] && break
      [ "$d" = "pci0000:00" ] && break
      case "$d" in pci*) break;; esac
    done
  done

  echo
  echo "===== 5. 所有带 ACS 的端口（全机） ====="
  for d in /sys/bus/pci/devices/*; do
    b=$(basename "$d")
    acs=$(lspci -vvv -s "$b" 2>/dev/null | grep -E "ACSCtl:" | head -1 | sed 's/.*ACSCtl:\t*//')
    [ -n "$acs" ] && echo "$b  $(lspci -nn -s "$b" 2>/dev/null | cut -d' ' -f2- | cut -c1-70)  |  $acs"
  done 2>/dev/null | head -40

  echo
  echo "===== 6. 所有 PCI bridge 列表 ====="
  lspci -nn | grep -E "PCI bridge|PCIe" | head -50

  echo
  echo "===== 7. ixsmi topo / numa 信息 ====="
  ixsmi topo 2>&1 | head -30
  ixsmi --help 2>&1 | grep -iE "topo|numa|p2p" | head -5

  echo
  echo "===== 8. 每张卡与 NUMA 的本地核 / PCIe 速率 ====="
  for bdf in $(lspci -Dnn | grep -iE "1e3e|Processing accelerator" | awk '{print $1}'); do
    echo "$bdf numa=$(cat /sys/bus/pci/devices/$bdf/numa_node 2>/dev/null) $(lspci -vv -s "$bdf" 2>/dev/null | grep -E 'LnkCap:|LnkSta:' | tr '\n' ' ' | cut -c1-160)"
  done

  echo
  echo "### 完成：235 PCIe 拓扑 / ACS / NUMA"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
