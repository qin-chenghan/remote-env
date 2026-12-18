#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。找到 /home/qch/scripts/cpubind_compare.md 与 litehost_compat_*cpubind* 目录，
#   读全文 + 目录结构 + 原始数据样例。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：读 cpubind_compare.md 与相关目录"

  echo
  echo "===== 1. /home/qch/scripts/cpubind_compare.md 全文 ====="
  cat /home/qch/scripts/cpubind_compare.md 2>/dev/null

  echo
  echo "===== 2. /home/qch/scripts/vllmBench 目录树（两层）====="
  ls -la /home/qch/scripts/vllmBench/ 2>/dev/null | head -40
  echo "-- mtime/size --"
  find /home/qch/scripts/vllmBench -maxdepth 2 -type d 2>/dev/null | head -40

  echo
  echo "===== 3. cpubind 目录内容 ====="
  for d in /home/qch/scripts/vllmBench/*cpubind*; do
    [ -d "$d" ] || continue
    echo "-- $d --"
    ls -la "$d" 2>/dev/null | head -15
    echo "  时间: $(stat -c '%y' "$d" 2>/dev/null)"
  done

  echo
  echo "===== 4. 脚本里 CPU_RANGE 在 cpubind 相关 run 时的值 ====="
  ls /home/qch/scripts/vllmBench/*cpubind*/logs/ 2>/dev/null | head -30
  for f in $(ls /home/qch/scripts/vllmBench/*cpubind*/logs/*.log 2>/dev/null | head -40); do
    grep -m1 -E "CPU_RANGE=|绑核|taskset" "$f" 2>/dev/null | sed "s#^#  $(basename $(dirname $(dirname $f)))/$(basename $f): #" | cut -c1-180
  done | sort -u | head -25

  echo
  echo "===== 5. 日期 ====="
  for d in /home/qch/scripts/vllmBench/*cpubind*; do
    [ -d "$d" ] && echo "  $(stat -c '%y' "$d" | cut -d. -f1)  $(basename $d)"
  done

  echo
  echo "===== 6. 有没有其它 cpubind/binding 相关脚本 ====="
  ls -la /home/qch/scripts/*.md /home/qch/scripts/*.sh 2>/dev/null | head -40

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo; echo "### exit: $rc"; echo "### log: $OUT"; exit "$rc"
