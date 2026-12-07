#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。重启后重新检查 GPU 枚举（PCIe、槽位、驱动、设备节点、内核日志），
#       不做任何修改。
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
  echo "### script: 重启后 GPU 枚举复查（只读）"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== 0. 基本信息 =="
  date -Is
  uptime
  echo "boot: $(who -b 2>/dev/null)"
  uname -r

  echo
  echo "== 1. 显示/加速类设备 =="
  lspci -nn | grep -Ei 'vga|3d|display|accel' || echo "无显示/加速类设备"
  echo "-- 厂商 ID 分布 --"
  lspci -nn | grep -oE '\[[0-9a-f]{4}:[0-9a-f]{4}\]' | cut -d: -f1 | tr -d '[' | sort | uniq -c | sort -rn
  echo "-- 常见 GPU 厂商计数 --"
  for v in 10de:NVIDIA 1e3e:Iluvatar 1f4b:MetaX; do
    id=${v%%:*}
    name=${v#*:}
    echo "$name($id): $(lspci -nn -d "$id::" 2>/dev/null | wc -l)"
  done

  echo
  echo "== 2. PCI 拓扑 =="
  lspci -tv 2>/dev/null | head -60

  echo
  echo "== 3. 槽位 =="
  dmidecode -t slot 2>/dev/null | grep -E 'Designation|Type:|Current Usage|Bus Address' || echo "dmidecode slot 不可用"
  for b in 40:00.0 16:04.0 17:00.0; do
    f="$(lspci -s "$b" 2>/dev/null)"
    echo "-- $b: ${f:-无设备}"
    if [ -n "$f" ]; then
      lspci -vv -s "$b" 2>/dev/null | grep -E 'LnkCap:|LnkSta:|Kernel driver in use'
    fi
  done

  echo
  echo "== 4. 驱动与设备节点 =="
  lsmod 2>/dev/null | grep -Ei 'nvidia|nouveau|iluvatar|ixcore|metax|mx' || echo "无 GPU 相关模块"
  ls -l /dev/nvidia* /dev/iluvatar* /dev/dri /dev/mxcd 2>/dev/null || echo "无 GPU 设备节点"
  for t in nvidia-smi ixsmi mx-smi; do
    if command -v "$t" >/dev/null 2>&1; then
      echo "-- $t"
      timeout 15 "$t" 2>&1 | head -25
    fi
  done

  echo
  echo "== 5. 内核日志 =="
  dmesg 2>/dev/null | grep -Ei 'nvidia|iluvatar|nouveau|pcie.*(error|fail)|AER|BAR [0-9]' | tail -40 || true

  echo
  echo "== 6. 电源 =="
  if command -v ipmitool >/dev/null 2>&1; then
    timeout 20 ipmitool sensor list 2>/dev/null | grep -Ei 'PSU|Power' | head -10
  fi

  # ---- 命令结束 ----

  set +x
  true
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
