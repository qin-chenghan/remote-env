#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 192 上优化组件可得性：CPU/NUMA、插件、hugetext、mimalloc、liblitehost.so 架构。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 优化组件 + CPU/NUMA"

  echo
  echo "===== 1. CPU / NUMA（决定 CPU_RANGE）====="
  lscpu 2>/dev/null | grep -E '^CPU\(s\)|^NUMA|^Model name|^Socket|^Core|^Thread' | head
  numactl -H 2>/dev/null | head -14 || echo "numactl 无"
  echo "-- GPU PCI ----"
  lspci 2>/dev/null | grep -iE '1e3e' | head -4
  echo "-- 各 GPU 的 NUMA node --"
  for b in $(lspci -D 2>/dev/null | grep -iE '1e3e' | awk '{print $1}'); do
    n=$(cat /sys/bus/pci/devices/$b/numa_node 2>/dev/null); echo "$b numa=$n"
  done

  echo
  echo "===== 2. 绑核现状：哪些核空闲 ====="
  ls /sys/devices/system/cpu/online 2>/dev/null && cat /sys/devices/system/cpu/online 2>/dev/null

  echo
  echo "===== 3. 插件 (prefill_fuse / qkkv) 是否存在 ====="
  ls -ld /home/qch/1201analysis/prefill_fuse/plugin 2>/dev/null || echo "无 prefill_fuse plugin"
  ls -ld /home/qch/1204analysis/qkkv/plugin 2>/dev/null || echo "无 qkkv plugin"
  ls -ld /home/qch/1204analysis/qkkv/build 2>/dev/null || echo "无 qkkv build"
  ls -ld /home/qch/1201analysis 2>/dev/null | head -3

  echo
  echo "===== 4. hugetext root 是否存在 ====="
  ls -ld /home/z30059427/hugetext_20261112/root 2>/dev/null || echo "无 hugetext root"
  ls -d /home/*/hugetext* 2>/dev/null | head -5

  echo
  echo "===== 5. mimalloc 是否存在 ====="
  ls -l /home/ssh_t/mimalloc-3.6.1/build/libmimalloc.so.3.6 2>/dev/null || echo "无 mimalloc lib"
  ls -ld /home/ssh_t 2>/dev/null || echo "无 /home/ssh_t"

  echo
  echo "===== 6. litehost_perf 目录现状 + liblitehost.so 架构 ====="
  ls -ld /home/qch/scripts/litehost_perf 2>/dev/null || echo "litehost_perf 未在 scripts"
  ls -ld /home/qch/env/litehost_perf 2>/dev/null
  if [ -f /home/qch/scripts/litehost_perf/liblitehost.so ]; then
    file /home/qch/scripts/litehost_perf/liblitehost.so 2>/dev/null
  fi
  echo "-- 构建工具（重建 x86 liblitehost.so 用）--"
  command -v g++ make gcc 2>/dev/null

  echo
  echo "===== 7. /opt/corex311 python3 ====="
  ls -l /opt/corex311/bin/python3 /opt/corex311/bin/python 2>/dev/null

  echo
  echo "===== 8. 模型 ====="
  ls -ld /home/models/Qwen3-32B-W8A8 2>/dev/null && ls /home/models/Qwen3-32B-W8A8 | head -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
