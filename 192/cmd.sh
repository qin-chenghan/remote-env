#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。192 装驱动前置检查 + 确认待装文件到位。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
K=$(uname -r)

{
  echo "### server: $SERVER user=$(whoami) kernel=$K"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：驱动安装前置检查"

  echo
  echo "===== 1. 待装文件（/home/qch/env）====="
  ls -lh /home/qch/env/*.run /home/qch/env/*.tar* 2>/dev/null
  echo "-- 若为空，说明还没传完 --"

  echo
  echo "===== 2. 内核 build/headers（编译 iluvatar.ko 必需）====="
  echo "运行内核: $K"
  ls -ld /lib/modules/$K/build /lib/modules/$K/source 2>&1
  echo "-- 关键头文件 --"
  ls /lib/modules/$K/build/Makefile /lib/modules/$K/build/include/linux/kconfig.h 2>&1
  echo "-- 已装 kernel-devel --"
  rpm -qa 2>/dev/null | grep -iE "kernel-(devel|headers|modules)" | head
  echo "-- /lib/modules 下有哪些内核 --"
  ls -1 /lib/modules/ 2>/dev/null

  echo
  echo "===== 3. 编译工具链 ====="
  for t in gcc make ld xz dkms; do printf '%-6s: ' "$t"; command -v "$t" 2>/dev/null || echo 无; done
  gcc --version 2>/dev/null | head -1

  echo
  echo "===== 4. 当前是否已有 iluvatar.ko / 已装 corex ====="
  find /lib/modules/$K -name 'iluvatar*.ko*' 2>/dev/null | xargs -r ls -lh 2>/dev/null
  lsmod 2>/dev/null | grep -iE 'iluvatar|itrfs'
  ls -d /usr/local/corex* 2>/dev/null
  echo "-- /etc/modules-load.d/iluvatar.conf --"; cat /etc/modules-load.d/iluvatar.conf 2>/dev/null || echo "不存在"

  echo
  echo "===== 5. GPU 与 /dev ====="
  lspci 2>/dev/null | grep -iE '1e3e' | head
  ls -l /dev/iluvatar* 2>/dev/null || echo "无 /dev/iluvatar*"

  echo
  echo "===== 6. docker 现状（为 load 镜像准备）====="
  docker --version 2>&1
  docker info --format 'RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Driver: {{.Driver}} | Version: {{.ServerVersion}}' 2>&1 | head -2
  df -h / /home 2>/dev/null | grep -vE '^tmpfs'
  echo "-- /home/qch/env 所在盘 --"; df -h /home/qch/env 2>/dev/null | tail -1

  echo
  echo "===== 7. 所有块设备 / 挂载点（找空闲大盘）====="
  echo "-- lsblk --"; lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT 2>/dev/null
  echo "-- df 全量 --"; df -hT 2>/dev/null | grep -vE '^tmpfs|^devtmpfs'
  echo "-- 未挂载/未使用的分区与卷 --"; lsblk -o NAME,SIZE,TYPE,MOUNTPOINT,FSTYPE | grep -vE 'part|disk' | head -40
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
