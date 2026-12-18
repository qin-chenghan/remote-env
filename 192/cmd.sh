#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。192 通信路径排查：P2P 拓扑/驱动参数/PCI 路径/IOMMU + 按 decode/prefill 分桶通信 kernel。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
AN=$D/analysis
IX=$D/vllmBench-final/1219-final-ixsys-base_20261217_183401/bs8_in128_out128/bs8_in128_out128.ixsys.ptrace

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 通信路径排查（拓扑/P2P/参数/IOMMU + 分步 kernel 分桶）"

  echo
  echo "===== 1. iluvatar 驱动参数（P2P 相关） ====="
  for f in itr_p2p_disable_link_port itr_p2p_disable_switch_port itr_multi_compute_engine itr_disable_kthread_affinity itr_sched_policy itr_uva; do
    printf "%s=%s\n" "$f" "$(cat /sys/module/iluvatar/parameters/$f 2>/dev/null)"
  done

  echo
  echo "===== 2. ixsmi topo -m ====="
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi topo -m 2>&1 | head -16

  echo
  echo "===== 3. GPU PCI 路径与根桥 ====="
  for b in 85:00.0 88:00.0 e5:00.0 e8:00.0; do
    echo "$b: $(readlink -f /sys/bus/pci/devices/0000:$b 2>/dev/null | sed 's|/sys/devices/||')"
  done
  echo "--- pci root ---"
  ls /sys/bus/pci/devices/0000:00:00.0 2>/dev/null >/dev/null && echo ok

  echo
  echo "===== 4. IOMMU / ACS / cmdline ====="
  cat /proc/cmdline
  dmesg 2>/dev/null | grep -iE "iommu|amd-vi|acs|p2p" | head -10
  for b in 85:00.0 88:00.0 e5:00.0 e8:00.0; do
    echo "-- $b --"
    lspci -vvv -s "$b" 2>/dev/null | grep -iE "ACSCtl|AtnsCtl|LnkSta:|LnkCap:" | head -4
  done
  echo "--- p2p 开关文件/环境 ---"
  ls /sys/module/iluvatar/parameters/ | grep -i p2p

  echo
  echo "===== 5. 按 decode/prefill 分桶的 kernel（ixsys 128/128） ====="
  cp -f "$DIR/comm_by_step.py" "$AN/comm_by_step.py"
  python3 "$AN/comm_by_step.py" "$IX" 2>&1 | head -70

  echo
  echo "===== 6. 采集进度 ====="
  tail -8 "$D/final_base_run.log" 2>/dev/null
  pgrep -af 'run_1219|vllmBench_lite_final|api_server|ixsys|bench serve' | grep -v pgrep | head -5 || echo "无采集进程"
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  du -sh "$D"/vllmBench-final/1219-final-* 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
