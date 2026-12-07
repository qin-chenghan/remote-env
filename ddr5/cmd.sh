#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。确认 BIOS/整机标识是否与重启前一致（槽位名从 SLOT1-3 变成 SLOT4-6）。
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
  echo "### script: BIOS/整机标识复查（只读）"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== BIOS =="
  dmidecode -t bios 2>/dev/null || echo "dmidecode bios 不可用"

  echo
  echo "== System =="
  dmidecode -t system 2>/dev/null

  echo
  echo "== Baseboard =="
  dmidecode -t baseboard 2>/dev/null

  echo
  echo "== 槽位变化对照 =="
  dmidecode -t slot 2>/dev/null | grep -E 'Designation|Current Usage|Bus Address'

  # ---- 命令结束 ----

  set +x
  true
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
