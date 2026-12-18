#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 grub cmdline / 内核是否支持 pci=disable_acs / 当前 ACS 状态。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：grub cmdline / pci=disable_acs 支持 / ACS 现状"

  echo
  echo "===== 1. 当前内核 cmdline ====="
  cat /proc/cmdline

  echo
  echo "===== 2. grub 配置 ====="
  ls -la /boot/grub2/grub.cfg /boot/efi/EFI/*/grub.cfg 2>/dev/null
  grep -n "linux\|linuxefi\|GRUB_CMDLINE" /boot/grub2/grub.cfg 2>/dev/null | head -10
  echo "--- /etc/default/grub ---"
  cat /etc/default/grub 2>/dev/null
  echo "--- grub2-mkconfig / grubby ---"
  which grub2-mkconfig grubby 2>/dev/null

  echo
  echo "===== 3. 内核是否支持 pci=disable_acs ====="
  modinfo pci 2>/dev/null | head -3 || true
  ls /lib/modules/$(uname -r)/kernel/drivers/pci/ 2>/dev/null | head -5
  strings /usr/lib/modules/$(uname -r)/kernel/drivers/pci/pci.ko* 2>/dev/null | grep -i "disable_acs" | head -5
  strings /lib/modules/$(uname -r)/kernel/drivers/pci/pci.ko* 2>/dev/null | grep -i "disable_acs" | head -5

  echo
  echo "===== 4. 当前 ACS 状态（switch 下游口） ====="
  for d in 82:00.0 84:00.0 e2:00.0 e4:00.0; do
    echo "-- $d --"
    lspci -vvv -s $d 2>/dev/null | grep -iE "ACSCtl|AtnsCtl"
  done

  echo
  echo "===== 5. 模型下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -2 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
  pgrep -af 'dl_ms' | grep -v pgrep | head -2 || echo "无下载进程"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
