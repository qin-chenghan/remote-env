#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 203 找 x86 liblitehost.so（或 litehost_perf 目录）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 找 x86 liblitehost.so"

  echo
  echo "===== 1. 全盘找 liblitehost.so ====="
  find /home /opt /usr/local /root -maxdepth 6 -name 'liblitehost.so' 2>/dev/null | head -20

  echo
  echo "===== 2. 逐一看架构 ====="
  for f in $(find /home /opt /usr/local /root -maxdepth 6 -name 'liblitehost.so' 2>/dev/null | head -20); do
    echo "-- $f --"; file "$f" 2>/dev/null; ls -l "$f" 2>/dev/null
  done

  echo
  echo "===== 3. 找 litehost_perf 目录（含 lhctl.py / vllmBench_lite.sh）====="
  find /home /opt -maxdepth 5 -name 'lhctl.py' 2>/dev/null | head -15
  find /home /opt -maxdepth 5 -type d -name 'litehost*' 2>/dev/null | head -15

  echo
  echo "===== 4. ls 提到的目录 ====="
  for d in /home/qch/scripts/litehost_perf /home/qch/litehost_perf_opt /home/qch/litehost_perf /home/qch/transfer/litehost_perf /home/z30059427/litehost_perf /home/z30059427/litehost_perf_py312; do
    [ -d "$d" ] && { echo "-- $d --"; ls -l "$d" 2>/dev/null | grep -E 'liblitehost|vllmBench|lhctl|litehost.c' | head -6; [ -f "$d/liblitehost.so" ] && file "$d/liblitehost.so"; }
  done

  echo
  echo "===== 5. 找 x86 的 liblitehost 其它副本（不叫.so 也算）====="
  find /home -maxdepth 6 -name 'litehost.c' 2>/dev/null | head -10
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
