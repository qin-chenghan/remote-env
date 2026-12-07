#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。ddr5 第二轮：PCI 上完全没有 10de 设备，确认是槽位未插卡/未供电/BIOS 未枚举，
#       还是主板没有可用插槽。不安装软件，不改内核参数，不动文件。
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
  echo "### script: ddr5 PCI 插槽与 BMC 只读检查"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== 1. PCI 设备全量清单 =="
  echo "设备总数: $(lspci -nn 2>/dev/null | wc -l)"
  lspci -nn 2>/dev/null
  echo "-- 拓扑 --"
  lspci -t 2>/dev/null

  echo "== 2. 按 class 统计（含非 GPU 的 3D controller） =="
  for c in /sys/bus/pci/devices/*/class; do cat "$c" 2>/dev/null; done | sort | uniq -c
  echo "-- class 0300/0302/0380（VGA/3D/其他显示） --"
  for d in /sys/bus/pci/devices/*; do
    c=$(cat "$d/class" 2>/dev/null)
    case "$c" in
      0x0300*|0x0302*|0x0380*)
        echo "$(basename "$d") class=$c vendor=$(cat "$d/vendor") device=$(cat "$d/device") driver=$(basename "$(readlink -f "$d/driver" 2>/dev/null)" 2>/dev/null)"
        ;;
    esac
  done

  echo "== 3. PCIe 槽位状态（sysfs） =="
  ls -l /sys/bus/pci/slots/ 2>/dev/null || echo "无 /sys/bus/pci/slots"
  for s in /sys/bus/pci/slots/*; do
    [ -e "$s" ] || continue
    echo "--- $s"
    for f in power attention adapter address; do
      [ -e "$s/$f" ] && echo "$f=$(cat "$s/$f" 2>/dev/null)"
    done
  done

  echo "== 4. 链路状态（找降速/未训练的端口） =="
  lspci -vv 2>/dev/null | awk '/^[0-9a-f]/{dev=$0} /LnkSta:/{print dev; print "   "$0}'

  echo "== 5. SMBIOS：整机与插槽 =="
  command -v dmidecode >/dev/null || echo "dmidecode 不存在"
  dmidecode -t system 2>&1 | head -20
  dmidecode -t baseboard 2>&1 | head -15
  dmidecode -t bios 2>&1 | head -12
  echo "-- 插槽 --"
  dmidecode -t slot 2>&1 | grep -E 'Designation|Type:|Current Usage|Bus Address|ID' | head -120

  echo "== 6. BMC/IPMI 资产与传感器（可能需 root） =="
  command -v ipmitool >/dev/null || echo "ipmitool 不存在"
  ipmitool fru 2>&1 | head -60
  ipmitool sdr 2>&1 | grep -iE 'gpu|psu|power|fan' | head -40
  ipmitool sel elist 2>&1 | tail -20

  echo "== 7. 内核日志里的 PCIe 训练/枚举异常 =="
  dmesg 2>/dev/null | grep -iE 'pcie.*(down|error|fail|train)|aer.*(error|corrected)|BAR [0-9]+.*(fail|no space)|not enough bus' | tail -40 || echo "dmesg 读取失败（可能需要 root）"
  journalctl -k -b 2>/dev/null | grep -iE 'pcie|nvidia|gpu' | tail -30 || echo "journalctl 读取失败"

  echo "== 8. 设备节点与其他加速器 =="
  ls /dev 2>/dev/null | grep -iE 'nvidia|dri|davinci|ascend|npu|iluvatar' || echo "/dev 下无加速器节点"
  ls -l /sys/class/drm 2>/dev/null || echo "无 /sys/class/drm"

  echo "== 9. 内存与电源余量 =="
  free -h | head -2
  cat /sys/class/power_supply/*/online 2>/dev/null || echo "无 power_supply"

  # ---- 命令结束 ----

  set +x
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
