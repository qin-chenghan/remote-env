#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入（grub 参数，不重启）**。备份 grub 配置 → grubby 加 pci=disable_acs_redir（8 个 switch 下游口）→ 校验。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
KERNEL=/boot/vmlinuz-6.6.0-145.3.22.153.oe2403sp3.x86_64
PARAM="pci=disable_acs_redir='82:00.0;82:04.0;84:00.0;87:00.0;e2:00.0;e2:04.0;e4:00.0;e7:00.0'"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：grubby 加 pci=disable_acs_redir（不重启）"

  echo
  echo "===== 1. 备份 ====="
  cp -a /boot/efi/EFI/openEuler/grub.cfg "/boot/efi/EFI/openEuler/grub.cfg.bak-$TS"
  cp -a /etc/default/grub "/etc/default/grub.bak-$TS" 2>/dev/null || true
  cp -a /boot/grub2/grub.cfg "/boot/grub2/grub.cfg.bak-$TS" 2>/dev/null || true
  ls -la "/boot/efi/EFI/openEuler/grub.cfg.bak-$TS" 2>/dev/null
  echo "回退: cp /boot/efi/EFI/openEuler/grub.cfg.bak-$TS /boot/efi/EFI/openEuler/grub.cfg"

  echo
  echo "===== 2. grubby 加参数 ====="
  echo "PARAM=$PARAM"
  grubby --update-kernel="$KERNEL" --args="$PARAM" 2>&1

  echo
  echo "===== 3. 校验 ====="
  echo "--- grubby --info=DEFAULT ---"
  grubby --info=DEFAULT 2>/dev/null | grep -E "^args="
  echo "--- EFI grub.cfg 的 linuxefi 行 ---"
  grep -n "linuxefi" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null | head -4
  if grep -q "disable_acs_redir" /boot/efi/EFI/openEuler/grub.cfg 2>/dev/null; then
    echo "OK: EFI grub.cfg 已含 disable_acs_redir"
  else
    echo "WARN: EFI grub.cfg 未含，写 /etc/default/grub 后 grub2-mkconfig 到 EFI 路径"
    if ! grep -q "disable_acs_redir" /etc/default/grub 2>/dev/null; then
      sed -i "s|^GRUB_CMDLINE_LINUX=\"\(.*\)\"|GRUB_CMDLINE_LINUX=\"\1 $PARAM\"|" /etc/default/grub
    fi
    grep -n "GRUB_CMDLINE_LINUX=" /etc/default/grub
    grub2-mkconfig -o /boot/efi/EFI/openEuler/grub.cfg 2>&1 | tail -3
    grep -n "disable_acs_redir" /boot/efi/EFI/openEuler/grub.cfg | head -3
  fi

  echo
  echo "===== 4. 下载进度（未重启，下载继续） ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
  pgrep -af dl_ms | grep -v pgrep | head -2 || echo "下载已结束"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
echo "生效需重启；确认后执行 reboot"
