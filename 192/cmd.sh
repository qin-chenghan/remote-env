#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(装驱动，编 iluvatar.ko)**。192 安装 corex-driver 5.0.0 x86_64。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

RUN=/home/qch/env/corex-driver-linux64-5.0.0_x86_64.run

{
  echo "### server: $SERVER host=$(hostname) kernel=$(uname -r)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：装 corex 驱动 5.0.0"

  echo
  echo "===== 1. 装前状态 ====="
  lsmod | grep -iE 'iluvatar' || echo "iluvatar 未加载"
  ls -d /usr/local/corex* 2>/dev/null || echo "无 corex 用户态"
  ls /dev/iluvatar* 2>/dev/null || echo "无 /dev/iluvatar*"
  echo "-- run 包 --"; ls -lh "$RUN" 2>&1

  echo
  echo "===== 2. 运行驱动安装器（--silent，自动编 ko）====="
  echo "-- 先看 help --"
  bash "$RUN" --help 2>&1 | head -20 || true

  echo
  echo "-- 执行安装 --"
  # --silent 静默；--dkms 走 dkms；--no-opengl 可选。先试 silent
  bash "$RUN" --silent 2>&1 | tail -40
  rc=$?
  echo "installer exit=$rc"

  echo
  echo "===== 3. 装后验证 ====="
  echo "-- 内核模块文件 --"
  find /lib/modules/$(uname -r) -name 'iluvatar*.ko*' 2>/dev/null | xargs -r ls -lh 2>/dev/null
  echo "-- 尝试加载 --"
  modprobe iluvatar 2>&1; lsmod | grep -iE 'iluvatar' || echo "仍未加载"
  echo "-- 设备节点 --"
  ls -l /dev/iluvatar* 2>/dev/null || echo "无 /dev/iluvatar*"
  echo "-- 用户态 --"
  ls -d /usr/local/corex* 2>/dev/null
  echo "-- ixsmi --"
  (which ixsmi && ixsmi 2>&1 | grep -E 'BI-V|MiB' | head -8) 2>&1 || echo "ixsmi 不可用"
  echo "-- dkms 状态 --"
  dkms status 2>/dev/null | grep -iE 'iluvatar|corex' || echo "dkms 无 corex 记录"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
