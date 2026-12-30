#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。18132 新机摸底：OS/CPU/内存/磁盘/NUMA、PCI 上是否有 NVIDIA L20、
#   内核与驱动/模块状态（nvidia-smi 是否缺失）、设备节点、容器/网络。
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
  echo "### 只读：L20 新机摸底（不装驱动、不加载模块）"
  echo

  echo "===== 1. 系统 / 内核 ====="
  uname -a
  cat /etc/os-release 2>/dev/null | head -8
  echo "-- 已安装内核 --"
  rpm -qa 2>/dev/null | grep -E "^kernel|nvidia|dkms|elfutils" | sort | head -30 || \
    dpkg -l 2>/dev/null | grep -E "linux-(image|headers|modules)|nvidia|dkms" | head -30 || true
  echo "-- CPU / 内存 / NUMA --"
  nproc; lscpu 2>/dev/null | grep -E "Model name|^Architecture|Socket|NUMA|Thread|Core" | head -10
  free -h 2>/dev/null | head -5
  command -v numactl >/dev/null && numactl --hardware | grep -E "available|node [0-9]+ cpus" | head -8 || echo "(无 numactl)"
  echo "-- 磁盘 --"
  df -h 2>/dev/null | grep -vE "tmpfs|devtmpfs" | head -15
  echo

  echo "===== 2. PCI 上的 NVIDIA / L20 ====="
  command -v lspci >/dev/null && echo "lspci: $(command -v lspci)" || echo "(无 lspci：pciutils 未装)"
  lspci 2>/dev/null | grep -iE "nvidia|3d controller|vga|display" | head -20 || echo "(lspci 无匹配或无 lspci)"
  echo "-- sysfs 找 NVIDIA 设备（vendor 10de）--"
  for d in /sys/bus/pci/devices/*; do
    [[ -f "$d/vendor" ]] && grep -qi "0x10de" "$d/vendor" 2>/dev/null && {
      echo "DEV $d"
      echo "  class=$(cat "$d/class" 2>/dev/null) device=$(cat "$d/device" 2>/dev/null)"
      echo "  driver=$(basename "$(readlink "$d/driver" 2>/dev/null)" 2>/dev/null || echo none)"
      echo "  numa=$(basename "$(readlink "$d/numa_node" 2>/dev/null)" 2>/dev/null) numa_node=$(cat "$d/numa_node" 2>/dev/null)"
      lspci -s "$(basename "$d")" 2>/dev/null | head -1
    }
  done
  echo "-- kernel 是否识别过 nvidia --"
  dmesg 2>/dev/null | grep -iE "nvidia|L20|10de" | tail -20 || echo "(dmesg 无 nvidia 记录或无权限)"
  echo

  echo "===== 3. 驱动 / 工具现状 ====="
  command -v nvidia-smi && ls -la "$(command -v nvidia-smi)" || echo "nvidia-smi: 不在 PATH"
  command -v nvidia-smi >/dev/null && nvidia-smi 2>&1 | head -10 || true
  echo "-- nvidia 相关包/文件 --"
  dnf list installed 2>/dev/null | grep -i nvidia | head -10 || true
  ls -la /usr/local/cuda* /usr/lib/x86_64-linux-gnu/libcuda.so* /usr/lib/aarch64-linux-gnu/libcuda.so* 2>/dev/null | head -10 || true
  echo "-- nvidia 模块 --"
  lsmod 2>/dev/null | grep -i nvidia || echo "(nvidia 模块未加载)"
  modinfo nvidia 2>&1 | head -5 || true
  echo "-- 设备节点 --"
  ls -la /dev/nvidia* 2>&1 | head -10
  echo

  echo "===== 4. 容器 / 网络 / 用户 ====="
  whoami; echo "HOME=$HOME"
  command -v docker && docker ps -a --format '{{.Names}} {{.Image}} {{.Status}}' 2>&1 | head -15 || echo "(无 docker)"
  hostname -I 2>/dev/null | head -2
  echo "-- 外网可达性（只读探测）--"
  timeout 5 bash -c "</dev/tcp/mirrors.aliyun.com/443" 2>&1 && echo "aliyun 443 OK" || echo "aliyun 443 不可达"
  timeout 5 bash -c "</dev/tcp/developer.download.nvidia.com/443" 2>&1 && echo "nvidia 443 OK" || echo "nvidia 443 不可达"
  echo "-- dkms / gcc / make（装驱动前提）--"
  for c in gcc make dkms; do command -v $c >/dev/null && echo "$c: $(command -v $c)" || echo "$c: 无"; done
  gcc --version 2>/dev/null | head -1

  echo
  echo "### 完成：18132 L20 摸底"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
