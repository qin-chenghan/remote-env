#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 GPU 侧硬件：PCIe 链路、ixsmi 完整属性、ECC、VBIOS、dmesg；同时看 base 采集进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：GPU 硬件属性（PCIe/ECC/VBIOS/功率）+ base 采集进度"

  echo
  echo "===== 1. PCIe 链路（4 卡） ====="
  for d in 0000:85:00.0 0000:88:00.0 0000:e5:00.0 0000:e8:00.0; do
    echo "== $d"
    echo "gen: $(cat /sys/bus/pci/devices/$d/current_link_speed 2>/dev/null) (max $(cat /sys/bus/pci/devices/$d/max_link_speed 2>/dev/null))"
    echo "width: $(cat /sys/bus/pci/devices/$d/current_link_width 2>/dev/null) (max $(cat /sys/bus/pci/devices/$d/max_link_width 2>/dev/null))"
  done

  echo
  echo "===== 2. ixsmi -q 关键行（4 卡） ====="
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi -q 2>/dev/null | grep -E "Product Name|Serial Number|VBIOS|PCIe Generation|Current  |Link Width|Ecc Mode|Current         |Power Limit|GPU Power Draw|^        SM|^        Memory|Max Clocks" | head -80

  echo
  echo "===== 3. dmesg 里 iluvatar 警告 ====="
  dmesg 2>/dev/null | grep -iE "iluvatar|corex|ixumd|i915|xid|error|fail" | tail -20

  echo
  echo "===== 4. base 采集进度 ====="
  pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | head -5 || echo "无采集进程"
  tail -20 /home/qch/scripts/litehost_perf/final_base_run.log 2>/dev/null
  echo "--- 结果目录 ---"
  ls -d /home/qch/scripts/litehost_perf/vllmBench-final/*/ 2>/dev/null
  du -sh /home/qch/scripts/litehost_perf/vllmBench-final/*/ 2>/dev/null | tail -3
  df -h /home | tail -1
  echo "--- 机器负载 ---"
  uptime
  echo "--- 采集进程中 64-127 实时 MHz ---"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: avg=%.0f min=%.0f max=%.0f MHz\n", s/n, mn, mx}'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
