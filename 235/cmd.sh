#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。235 硬件侧对齐检查（与 32/920B TP2 同项对比）：
#   CPU/内核开关、GPU PCIe 链路/ACS/MaxPayload、ixsmi 时钟与拓扑、NUMA 亲和。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

IXSMI="$(command -v ixsmi || echo /usr/local/corex/bin/ixsmi)"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 硬件侧对齐检查（TP2 950 vs 920B）"
  echo

  echo "===== 1. 内核 / cmdline ====="
  uname -a
  cat /proc/cmdline
  echo

  echo "===== 2. lscpu ====="
  lscpu | grep -vE "^Vulnerability"
  echo "-- lscpu -e 采样（0-3 / 90-100 / 190-200 / 285-295）--"
  lscpu -e | sed -n '1,5p;90,100p;190,200p;285,295p'
  echo

  echo "===== 3. NUMA ====="
  numactl --hardware 2>/dev/null | tail -8 || cat /sys/devices/system/node/node*/distance 2>/dev/null
  echo

  echo "===== 4. cpufreq ====="
  for p in /sys/devices/system/cpu/cpufreq/policy0 /sys/devices/system/cpu/cpufreq/policy96 /sys/devices/system/cpu/cpufreq/policy192 /sys/devices/system/cpu/cpufreq/policy288; do
    [ -d "$p" ] || continue
    echo "$p gov=$(cat $p/scaling_governor 2>/dev/null) cur=$(cat $p/cpuinfo_cur_freq 2>/dev/null) max=$(cat $p/cpuinfo_max_freq 2>/dev/null) min=$(cat $p/cpuinfo_min_freq 2>/dev/null)"
  done
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || echo NA)"
  echo

  echo "===== 5. 内核开关 ====="
  echo "thp.enabled:    $(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null)"
  echo "thp.defrag:     $(cat /sys/kernel/mm/transparent_hugepage/defrag 2>/dev/null)"
  echo "mthp:           $(for f in /sys/kernel/mm/transparent_hugepage/hugepages-*.enabled; do [ -f "$f" ] && echo -n "$(basename $f)=$(cat $f) "; done)"
  echo "numa_balancing: $(cat /proc/sys/kernel/numa_balancing 2>/dev/null)"
  echo "zswap.enabled:  $(cat /sys/module/zswap/parameters/enabled 2>/dev/null)"
  echo "aspm.policy:    $(cat /sys/module/pcie_aspm/parameters/policy 2>/dev/null)"
  echo "clocksource:    $(cat /sys/devices/system/clocksource/clocksource0/current_clocksource 2>/dev/null)"
  echo "cpuidle:        $(for d in /sys/devices/system/cpu/cpuidle/*; do echo -n "$(basename $d)=$(cat $d/current_driver 2>/dev/null),$(cat $d/current_governor 2>/dev/null) "; done)"
  echo "irqbalance:     $(pgrep -a irqbalance | head -1 || echo none)"
  echo "meminfo huge:   $(grep -iE 'AnonHugePages|FileHugePages|HugePages_Total|Hugepagesize' /proc/meminfo | tr '\n' ' ')"
  echo

  echo "===== 6. IOMMU / SMMU ====="
  echo "iommu_groups=$(ls /sys/kernel/iommu_groups 2>/dev/null | wc -l)"
  ls /sys/class/iommu 2>/dev/null | head -3
  dmesg 2>/dev/null | grep -iE "iommu:|arm-smmu-v3 .*Registered|smmu.bypass" | head -8
  echo

  echo "===== 7. ixsmi ====="
  "$IXSMI" 2>&1 | sed -n '1,45p'
  echo

  echo "===== 8. ixsmi topo -m ====="
  "$IXSMI" topo -m 2>&1 | head -30
  echo

  echo "===== 9. ixsmi topo -t ====="
  "$IXSMI" topo -t 2>&1 | head -70
  echo

  echo "===== 10. GPU PCIe 链路 / 参数 / NUMA ====="
  for b in $(lspci -nn 2>/dev/null | grep -i "1e3e" | cut -d' ' -f1); do
    echo "-- GPU $b"
    lspci -vv -s "$b" 2>/dev/null | grep -E "NUMA node|LnkCap:|LnkSta:|LnkCtl:|MaxPayload|MaxReadReq|ACSCtl:|ACSCap:" | head -10
    echo "  numa=$(cat /sys/bus/pci/devices/0000:$b/numa_node 2>/dev/null) cpulist=$(cat /sys/bus/pci/devices/0000:$b/local_cpulist 2>/dev/null) power=$(cat /sys/bus/pci/devices/0000:$b/power/control 2>/dev/null)"
  done
  echo

  echo "===== 11. 上游桥链路 / ACS 控制位（GPU 路径）====="
  for pl in 20:10.0 a0:08.0; do
    echo "-- root port $pl"
    lspci -vv -s "$pl" 2>/dev/null | grep -E "LnkCap:|LnkSta:|ACSCtl:|MaxPayload|MaxReadReq" | head -6
  done
  for b in 27:00.0 28:00.0 28:04.0 29:00.0 2a:00.0 2c:00.0 2d:00.0 a1:00.0 a2:00.0 a2:04.0 a3:00.0 a4:00.0 a6:00.0 a7:00.0; do
    echo "-- bridge $b"
    lspci -vv -s "$b" 2>/dev/null | grep -E "LnkCap:|LnkSta:|ACSCtl:|MaxPayload|MaxReadReq" | head -6
  done
  echo

  echo "===== 12. ixsmi -q（GPU 0-3：PCIe gen / 时钟 / 功耗 / ECC）====="
  for g in 0 1 2 3; do
    echo "-- GPU $g"
    "$IXSMI" -q -i "$g" 2>&1 | grep -E "Bus Id|PCIe Generation|Max  |Current|Link Width|Max  |Current|Clocks|SM |Memory |Max Clocks|Power Draw|Power Limit|Ecc Mode|Current  " | head -40
  done
  echo

  echo "===== 13. 容器与驱动版本 ====="
  docker ps --format '{{.Names}} {{.Status}} {{.Image}}' 2>/dev/null | head
  lsmod 2>/dev/null | grep -i iluvatar | head -3
  modinfo iluvatar 2>/dev/null | grep -E "^version|^filename|^parm" | head -40
  echo "-- GPU 0-3 板卡信息（Board ID / Serial / Position / VBIOS）--"
  for g in 0 1 2 3; do
    echo "-- GPU $g"
    "$IXSMI" -q -i "$g" 2>&1 | grep -E "Bus Id|Serial Number|VBIOS Version|MultiGPU Board|Board ID|Board Part Number|GPU Position|PCIe Generation|Max  |Current|Link Width" | head -20
  done
  echo

  echo "===== 13a. iluvatar 驱动模块参数 ====="
  for f in /sys/module/iluvatar/parameters/*; do printf "%s=%s\n" "$(basename "$f")" "$(cat "$f" 2>/dev/null)"; done
  echo

  echo "===== 14. 当前 GPU 占用 / 进程 ====="
  "$IXSMI" 2>&1 | grep -E "MiB /|No running processes" | head -8
  pgrep -af 'api_server|vllmBench' | grep -v "^$$ " | head -5 || echo "无 vllm 进程"
  echo

  echo "### 完成：235 硬件侧对齐检查"
} 2>&1 | tee "$OUT"
