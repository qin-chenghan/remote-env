#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 UEFI grub 实际配置 / 内核 config / pci=disable_acs 是否支持 / dmesg ACS。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
K=$(uname -r)
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：UEFI grub / kernel config / pci=disable_acs 支持"

  echo
  echo "===== 1. UEFI grub.cfg（当前启动项） ====="
  ls -la /boot/efi/EFI/openEuler/grub.cfg /boot/grub2/grub.cfg
  echo "-- EFI grub.cfg 里的 linux 行 --"
  grep -nE "^[[:space:]]*(linux|linuxefi)" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null | head -10
  echo "-- menuentry 行 --"
  grep -n "menuentry" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null | head -6
  echo "-- grubenv saved_entry --"
  cat /boot/efi/EFI/openEuler/grubenv 2>/dev/null; cat /boot/grub2/grubenv 2>/dev/null
  echo "-- ls /boot --"
  ls /boot/ | head -20

  echo
  echo "===== 2. kernel config: CONFIG_PCI / ACS ====="
  ls -la /boot/config-$K 2>/dev/null
  grep -E "^CONFIG_PCI|^CONFIG_PCI_|^CONFIG_IOMMU|^CONFIG_AMD_IOMMU" /boot/config-$K 2>/dev/null | head -20

  echo
  echo "===== 3. pci=disable_acs 支持（内核文档/源码/符号） ====="
  find /usr/share/doc /lib/modules/$K /usr/src -maxdepth 4 -name "kernel-parameters*" 2>/dev/null | head -5
  for f in $(find /usr/share/doc /lib/modules/$K -maxdepth 4 -name "kernel-parameters*" 2>/dev/null | head -3); do
    echo "-- $f --"; grep -n -A 6 "disable_acs" "$f" 2>/dev/null | head -30
  done
  echo "-- vmlinuz 里搜 disable_acs（可能压缩，仅参考） --"
  grep -a -c "disable_acs" /boot/vmlinuz-$K 2>/dev/null || echo "grep fail"
  ls /boot/vmlinuz-$K /boot/System.map-$K 2>/dev/null
  grep -n "acs" /boot/System.map-$K 2>/dev/null | grep -iE "pci_|acs" | head -10

  echo
  echo "===== 4. dmesg 里 ACS 相关 ====="
  dmesg 2>/dev/null | grep -iE "acs|pci.*disable" | head -10

  echo
  echo "===== 5. 下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -2 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
