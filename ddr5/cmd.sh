#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。ddr5（鲲鹏 920 DDR5）首次检查：L20 是否在 PCI 上、驱动/模块/NVML 是否就绪。
#       不安装任何软件，不改内核参数，不动文件。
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
  echo "### script: ddr5 显卡与驱动只读检查"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== 1. 主机与系统 =="
  uname -a
  uname -m
  head -6 /etc/os-release 2>/dev/null
  echo "kernel: $(uname -r)"
  nproc
  free -g | head -2
  lscpu 2>/dev/null | grep -E 'Model name|Architecture|Socket|NUMA node|Core|Thread' | head -10

  echo "== 2. PCI 上是否有 NVIDIA 设备 =="
  command -v lspci || echo "lspci 不存在"
  lspci -nn 2>/dev/null | grep -iE 'nvidia|10de|3d controller|display' || echo "lspci 未发现 NVIDIA/10de 设备"
  echo "-- 10de 设备数量 --"
  lspci -nn 2>/dev/null | grep -ic '10de'
  echo "-- sysfs 枚举（lspci 不可用时的兜底）--"
  for d in /sys/bus/pci/devices/*; do
    v=$(cat "$d/vendor" 2>/dev/null)
    if [ "$v" = "0x10de" ]; then
      echo "$(basename "$d") vendor=$v device=$(cat "$d/device" 2>/dev/null) class=$(cat "$d/class" 2>/dev/null) driver=$(basename "$(readlink -f "$d/driver" 2>/dev/null)" 2>/dev/null)"
    fi
  done

  echo "== 3. 每张卡的 PCI 详情（驱动绑定与链路） =="
  for bdf in $(lspci -Dn 2>/dev/null | grep -i '10de:' | awk '{print $1}'); do
    echo "--- $bdf"
    lspci -s "$bdf" -vv 2>/dev/null | grep -E 'Subsystem|Kernel driver in use|Kernel modules|LnkSta|LnkCap' | head -8
  done

  echo "== 4. 内核模块与驱动节点 =="
  lsmod | grep -iE 'nvidia|nouveau' || echo "无 nvidia/nouveau 模块"
  ls -l /dev/nvidia* 2>/dev/null || echo "无 /dev/nvidia* 设备节点"
  cat /proc/driver/nvidia/version 2>/dev/null || echo "无 /proc/driver/nvidia/version"
  cat /sys/module/nvidia/version 2>/dev/null || echo "无 /sys/module/nvidia/version"
  modinfo nvidia 2>/dev/null | head -5 || echo "modinfo nvidia 不可用"
  find "/lib/modules/$(uname -r)" -name 'nvidia*.ko*' 2>/dev/null | head -5 || true

  echo "== 5. nvidia-smi 与用户态库 =="
  command -v nvidia-smi || echo "nvidia-smi 不存在"
  nvidia-smi 2>&1 | head -15
  ldconfig -p 2>/dev/null | grep -i nvidia | head -10 || echo "ldconfig 无 nvidia 条目"
  for f in /usr/lib/aarch64-linux-gnu/libnvidia-ml.so* /usr/lib64/libnvidia-ml.so* /usr/lib/aarch64-linux-gnu/libcuda.so* /usr/lib64/libcuda.so*; do
    [ -e "$f" ] && ls -l "$f"
  done

  echo "== 6. 已安装的驱动/CUDA 包（只列名） =="
  if command -v rpm >/dev/null; then
    rpm -qa 2>/dev/null | grep -iE 'nvidia|cuda' | sort | head -30
  fi
  if command -v dpkg >/dev/null; then
    dpkg -l 2>/dev/null | grep -iE 'nvidia|cuda' | awk '{print $2, $3}' | sort | head -30
  fi
  command -v dkms >/dev/null && dkms status 2>/dev/null || echo "dkms 不可用"

  echo "== 7. 后续装驱动所需的内核构建环境 =="
  ls -ld "/lib/modules/$(uname -r)/build" 2>/dev/null || echo "无内核 build 目录"
  command -v gcc make 2>&1 | head -3

  echo "== 8. 内核日志中的显卡/驱动信息（可能需 root） =="
  dmesg 2>/dev/null | grep -iE 'nvidia|nvrm|nouveau|pcie|aer' | tail -30 || echo "dmesg 读取失败（可能需要 root）"

  echo "== 9. 模块黑名单与安全启动 =="
  grep -R -iE 'blacklist (nouveau|nvidia)' /etc/modprobe.d 2>/dev/null || echo "modprobe.d 无相关黑名单"
  command -v mokutil >/dev/null && mokutil --sb-state 2>&1 | head -3 || echo "mokutil 不可用"

  # ---- 命令结束 ----

  set +x
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
