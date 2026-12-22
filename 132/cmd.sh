#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。132 首次探测：基本硬件信息（CPU/内存/磁盘/OS/GPU/NUMA/容器）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 首次硬件信息探测（只读）"
  echo

  echo "== 0. 基本系统 =="
  uname -a
  (cat /etc/os-release 2>/dev/null | head -8) || true
  echo "nproc=$(nproc 2>/dev/null || echo unknown)"
  echo "whoami=$(whoami) uid=$(id -u)"
  echo "sudo_nopass=$( (sudo -n true 2>/dev/null && echo yes) || echo no )"
  echo "uptime=$(uptime 2>/dev/null || true)"

  echo
  echo "== 1. CPU =="
  (lscpu 2>/dev/null || cat /proc/cpuinfo | head -40) || true
  echo "-- 拓扑 (CPU,NODE,CORE,SOCKET) --"
  (lscpu -e=CPU,NODE,CORE,SOCKET 2>/dev/null | head -20) || true

  echo
  echo "== 2. 内存 =="
  (free -h 2>/dev/null || true)
  (cat /proc/meminfo 2>/dev/null | head -6) || true

  echo
  echo "== 3. NUMA =="
  (numactl --hardware 2>/dev/null || echo "numactl 不可用") || true
  (ls /sys/devices/system/node/ 2>/dev/null || true)

  echo
  echo "== 4. 磁盘 =="
  timeout 5 df -hT 2>/dev/null | head -20 || echo "(df 超时或不可用)"
  timeout 5 lsblk -d -o NAME,SIZE,TYPE,MODEL 2>/dev/null | head -20 || echo "(lsblk 超时或不可用)"

  echo
  echo "== 5. PCIe / GPU =="
  (timeout 5 lspci 2>/dev/null | grep -Ei 'vga|3d|display|accel|nvidia|ascend|npu|iluvatar|metax|hygon|amd' || echo "(lspci 无匹配或不可用)") || true
  echo "-- nvidia-smi --"
  (timeout 5 nvidia-smi 2>&1 | head -20) || true
  echo "-- npu-smi --"
  (timeout 5 npu-smi info 2>&1 | head -30) || true
  echo "-- ixsmi --"
  IXSMI="$(command -v ixsmi 2>/dev/null || echo /usr/local/corex/bin/ixsmi)"
  if [[ -x "$IXSMI" ]]; then timeout 5 "$IXSMI" --query-gpu=index,name,memory.total,memory.used --format=csv,noheader,nounits 2>&1 | head -20; else echo "ixsmi 不可用"; fi
  echo "-- /dev 设备节点 --"
  (ls /dev 2>/dev/null | grep -Ei 'nvidia|davinci|npu|accel|kfd|dri|ix' | head -30) || true

  echo
  echo "== 6. 容器 / 运行时 =="
  (command -v docker >/dev/null 2>&1 && timeout 5 docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>&1 | head -20 || echo "docker 不可用或无权") || true
  (command -v podman >/dev/null 2>&1 && timeout 5 podman ps -a 2>&1 | head -10 || true)
  (cat /proc/1/cgroup 2>/dev/null | head -5) || true
  (ls /.dockerenv 2>/dev/null && echo "in docker container") || true

  echo
  echo "== 7. 关键工具是否存在 =="
  for t in gcc g++ cmake python3 pip docker numactl hwloc-info nvidia-smi npu-smi ixsmi git; do
    printf '%-14s %s\n' "$t" "$(command -v "$t" 2>/dev/null || echo '-')"
  done

  echo
  echo "### 完成：132 硬件探测（只读）"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
