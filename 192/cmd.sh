#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入（grub 参数 + 重启）**。备份 grub → 加 pci=disable_acs_redir + amd_pstate=active → 校验 → 重启。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
KERNEL=/boot/vmlinuz-6.6.0-145.3.22.153.2403sp3.x86_64
KERNEL=/boot/vmlinuz-6.6.0-145.3.22.153.oe2403sp3.x86_64
ACS="pci=disable_acs_redir=82:00.0;82:04.0;84:00.0;87:00.0;e2:00.0;e2:04.0;e4:00.0;e7:00.0"
PSTATE="amd_pstate=active"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：grub 加 disable_acs_redir + amd_pstate=active → 校验 → 重启"

  echo
  echo "===== 1. 备份 ====="
  cp -a /boot/efi/EFI/openEuler/grub.cfg "/boot/efi/EFI/openEuler/grub.cfg.bak-$TS"
  cp -a /etc/default/grub "/etc/default/grub.bak-$TS" 2>/dev/null || true
  cp -a /boot/grub2/grub.cfg "/boot/grub2/grub.cfg.bak-$TS" 2>/dev/null || true
  ls -la "/boot/efi/EFI/openEuler/grub.cfg.bak-$TS"
  echo "回退: cp /boot/efi/EFI/openEuler/grub.cfg.bak-$TS /boot/efi/EFI/openEuler/grub.cfg && reboot"

  echo
  echo "===== 2. grubby 加参数 ====="
  echo "ACS=$ACS"
  echo "PSTATE=$PSTATE"
  grubby --update-kernel="$KERNEL" --args="$ACS" 2>&1
  grubby --update-kernel="$KERNEL" --args="$PSTATE" 2>&1

  echo
  echo "===== 3. 校验 EFI grub.cfg ====="
  grubby --info=DEFAULT 2>/dev/null | grep -E "^args="
  echo "--- EFI grub.cfg linuxefi ---"
  grep -n "linuxefi" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null | head -3
  if grep -q "disable_acs_redir" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null && grep -q "amd_pstate" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null; then
    echo "OK: EFI grub.cfg 含两个参数"
  else
    echo "WARN: EFI grub.cfg 未含参数，写 /etc/default/grub + grub2-mkconfig"
    grep -n "GRUB_CMDLINE_LINUX=" /etc/default/grub
    sed -i "s|^GRUB_CMDLINE_LINUX=\"\(.*\)\"|GRUB_CMDLINE_LINUX=\"\1 $ACS $PSTATE\"|" /etc/default/grub
    grep -n "GRUB_CMDLINE_LINUX=" /etc/default/grub
    grub2-mkconfig -o /boot/efi/EFI/openEuler/grub.cfg 2>&1 | tail -3
    grep -c "disable_acs_redir\|amd_pstate" /boot/efi/EFI/openEuler/grub.cfg
  fi
  echo "--- 确认 EFI grub.cfg 最终含两参数 ---"
  grep -n "disable_acs_redir" /boot/efi/EFI/openEuler/grub.cfg | head -2
  grep -n "amd_pstate" /boot/efi/EFI/openEuler/grub.cfg | head -2

  echo
  echo "===== 4. 重启 ====="
  echo "立即重启（5 秒后）..."
  sync
  (sleep 5; systemctl reboot) &
  echo "reboot 已排队；重启后重新登录执行后续检查"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
