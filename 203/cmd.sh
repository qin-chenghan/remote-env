#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。读 203 x86 litehost 的 build.json + so sha256（供 192 同步）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 x86 build.json + so sha256"

  echo
  echo "===== 1. liblitehost.build.json ====="
  cat "$D/liblitehost.build.json" 2>/dev/null

  echo
  echo "===== 2. so sha256 + file ====="
  sha256sum "$D/liblitehost.so" 2>/dev/null
  ls -l "$D/liblitehost.so"
  file "$D/liblitehost.so"

  echo
  echo "===== 3. VERSION 定义 ====="
  grep -n 'VERSION' "$D/lh_common.py" 2>/dev/null | head -5

  echo
  echo "===== 4. lhctl.py check (25-45 行) ====="
  sed -n '25,45p' "$D/lhctl.py" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
