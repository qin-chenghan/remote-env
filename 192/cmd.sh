#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(装驱动)**。Makeself 包，用 yes 喂 y 自动接受 EULA/确认；不带 vgpu、不带 itrfs。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

RUN=/home/qch/env/corex-driver-linux64-5.0.0_x86_64.run
L=/tmp/cx-drv-install.log

{
  echo "### server: $SERVER host=$(hostname) kernel=$(uname -r)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：装 corex 驱动（yes 喂 y，非交互）"

  echo
  echo "===== 1. 前置 ====="
  echo "kernel-devel build: $(ls -ld /lib/modules/$(uname -r)/build 2>&1)"
  df -h / /tmp | grep -vE '^tmpfs'
  lsmod | grep -i iluvatar || echo "iluvatar 未加载（干净）"

  echo
  echo "===== 2. 安装：yes | run --without-vgpu --disable-itrfs ====="
  : > "$L"
  yes | bash "$RUN" --without-vgpu --disable-itrfs --tmpdir=/tmp 2>&1 | tee "$L" | tail -50
  rc=${PIPESTATUS[1]}
  echo "installer exit=$rc"

  echo
  echo "===== 3. 装后验证 ====="
  echo "-- ko 文件 --"
  find /lib/modules/$(uname -r) -name 'iluvatar*.ko*' 2>/dev/null | xargs -r ls -lh 2>/dev/null
  echo "-- dkms --"; dkms status 2>/dev/null | grep -iE 'iluvatar|corex' || echo "无 dkms 记录"
  echo "-- 加载 --"; modprobe iluvatar 2>&1; lsmod | grep -iE 'iluvatar' || echo "未加载"
  echo "-- /dev --"; ls -l /dev/iluvatar* 2>/dev/null || echo "无 /dev/iluvatar*"
  echo "-- corex 用户态 --"; ls -d /usr/local/corex* 2>/dev/null
  echo "-- ixsmi --"; (which ixsmi && ixsmi 2>&1 | grep -E 'BI-V|MiB|Error|could not' | head -10) 2>&1 || echo "ixsmi 不可用"
  echo "-- 安装日志尾 --"; tail -15 "$L"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
