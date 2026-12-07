#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。查空槽（aa:00.0 / 95:00.0 / 95:04.0）的根端口链路状态、
#       完整 SMBIOS 槽位记录与对应内核日志，不做任何修改。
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
  echo "### script: 空槽根端口链路复查（只读）"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== 0. 基本 =="
  date -Is
  uptime

  echo
  echo "== 1. 完整 PCI 列表 =="
  lspci -nn

  echo
  echo "== 2. 空槽跟端口 =="
  for b in aa:00.0 95:00.0 95:04.0; do
    echo "-- $b"
    lspci -vv -s "$b" 2>/dev/null | grep -E 'Subsystem|Physical Slot|Bus #|LnkCap:|LnkSta:|DevSta:|Kernel driver in use' || echo "无此设备"
  done

  echo
  echo "== 3. 槽位完整 SMBIOS 记录 =="
  dmidecode -t slot 2>/dev/null || echo "dmidecode slot 不可用"

  echo
  echo "== 4. sysfs 链路与父设备 =="
  for d in 0000:aa:00.0 0000:95:00.0 0000:95:04.0; do
    echo "-- $d"
    if [ -d "/sys/bus/pci/devices/$d" ]; then
      for f in current_link_speed current_link_width max_link_speed max_link_width; do
        [ -r "/sys/bus/pci/devices/$d/$f" ] && echo "   $f: $(cat "/sys/bus/pci/devices/$d/$f")"
      done
      echo "   parent: $(basename "$(readlink -f "/sys/bus/pci/devices/$d/..")")"
    else
      echo "   不存在"
    fi
  done

  echo
  echo "== 5. 内核日志（对应 bus） =="
  dmesg 2>/dev/null | grep -Ei '0000:(aa|95|40):|link (up|down)|LnkSta' | tail -40 || true

  # ---- 命令结束 ----

  set +x
  true
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
