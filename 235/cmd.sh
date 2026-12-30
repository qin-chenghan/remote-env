#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。排查 235 上 GPU 设备消失（ixsmi 看不到设备）：是卡被拔了、
#   内核/驱动不匹配、驱动未加载，还是容器/设备节点问题。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：排查 GPU 设备消失"
  echo

  echo "===== 1. 系统 / 内核 ====="
  uname -a
  echo "-- 当前内核 --"
  cat /proc/cmdline
  echo "-- 已安装内核 --"
  rpm -qa | grep -E "^kernel|iluvatar|corex" | sort | head -20
  echo "-- 启动时间 / 负载 --"
  uptime
  echo

  echo "===== 2. PCI 上的天数卡 ====="
  echo "-- lspci 找 Iluvatar / 天数 --"
  lspci 2>&1 | grep -iE "iluvatar|1c5c|accelerator|processing|display|3D" | head -20 || echo "(lspci 无匹配)"
  echo "-- lspci 全量前 40 行 --"
  lspci 2>&1 | head -40
  echo "-- sysfs GPU 设备 --"
  ls -la /sys/bus/pci/drivers/ 2>/dev/null | grep -iE "iluvatar|corex" || echo "(无 iluvatar 驱动目录)"
  echo
  echo

  echo "===== 3. iluvatar 驱动 / 模块 ====="
  lsmod 2>/dev/null | grep -iE "iluvatar|corex" || echo "(iluvatar 模块未加载)"
  echo "-- module 信息 --"
  modinfo iluvatar 2>&1 | head -8 || echo "(modinfo 无)"
  echo "-- 尝试加载（只读探测会失败不修改） --"
  modprobe -n iluvatar 2>&1 | head -5 || true
  echo

  echo "===== 4. 设备节点 ====="
  ls -la /dev/iluvatar* 2>&1 | head -20
  echo "-- /dev 里其他相关 --"
  ls -la /dev/ | grep -iE "ilu|corex|dri" | head -10
  echo

  echo "===== 5. ixsmi / 驱动态 ====="
  command -v ixsmi; ls -la /usr/local/bin/ixsmi /usr/local/corex/bin/ixsmi 2>&1
  ixsmi 2>&1 | head -20 || echo "(ixsmi 无输出)"
  echo

  echo "===== 6. dmesg 近期 GPU/PCI/内核异常 ====="
  dmesg 2>/dev/null | grep -iE "iluvatar|corex|pci|AER|link|iommu|smmu" | tail -40 || echo "(无 dmesg 权限或无日志)"
  echo

  echo "===== 7. 容器与进程 ====="
  docker ps -a --format '{{.Names}} {{.Status}}' 2>&1 | head -10 || echo "(docker 不可用)"
  echo "-- 相关进程 --"
  pgrep -af "vllm|api_server|ixsys|vllmBench" | grep -v pgrep | head -5 || echo "(无)"
  echo

  echo "### 完成：GPU 设备消失排查"
} 2>&1 | tee "$OUT"
