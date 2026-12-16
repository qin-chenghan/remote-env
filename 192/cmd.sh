#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。校验 192 源 vs 184 目标 是否一致（文件数/字节数），供判断能否删源。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H184=141.61.11.184
DST=/home/models/141.61.11.192.bak

chk() {
  local p=$1
  # 文件数 + 总字节
  local n s
  n=$(find "$p" -type f 2>/dev/null | wc -l)
  s=$(find "$p" -type f -printf '%s\n' 2>/dev/null | awk '{t+=$1} END{print t+0}')
  echo "files=$n bytes=$s"
}

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：校验源与目标一致性"

  for M in Qwen3-8B Qwen3-32B; do
    echo
    echo "===== $M ====="
    echo "-- 192 源: $(chk /home/models/$M) --"
    echo "-- 184 dst: $(ssh -o BatchMode=yes -o ConnectTimeout=8 root@$H184 "find $DST/$M -type f | wc -l; find $DST/$M -type f -printf '%s\n' | awk '{t+=\$1} END{print t+0}'" 2>/dev/null | grep -vE 'Authorized|urllib3|warnings.warn' | paste -sd' ' - | awk '{print "files="$1" bytes="$2}') --"
    echo "-- 192 源 du --"; du -sh /home/models/$M 2>/dev/null
  done

  echo
  echo "===== 待删后可释放 ====="
  echo "删 /home/models/Qwen3-8B + Qwen3-32B 预计释放约 78G"
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
