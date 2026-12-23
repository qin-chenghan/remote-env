#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**轻量**。查看 /home/qch/plugins/hugetext 的内容；解包 zip 到 /home/qch/plugins/hugetext/（不编译）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
HG=$H/plugins/hugetext

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 轻量：检查并解包 hugetext 源码（不编译）"
  echo

  echo "===== 1. base 进度 ====="
  tail -2 $H/scripts/litehost_perf/base_run.log 2>/dev/null

  echo
  echo "===== 2. /home/qch/plugins/hugetext 内容 ====="
  ls -la "$HG" 2>/dev/null | head -20

  echo
  echo "===== 3. 解包 zip（若有） ====="
  for z in "$HG"/*.zip; do
    [ -f "$z" ] || continue
    echo "zip=$z"
    sha256sum "$z"
    unzip -l "$z" 2>&1 | head -30
    unzip -q -o "$z" -d "$HG" && echo "unpacked to $HG"
  done
  echo "-- 解包后结构（3 层）--"
  find "$HG" -maxdepth 3 | sort | head -40
  echo "-- 关键文件 --"
  for f in pkg/setup.py pkg/src/_hugetext.c pkg/src/hugetext.py root/sitecustomize.py; do
    find "$HG" -path "*$f" 2>/dev/null | head -2
  done

  echo
  echo "### 完成：hugetext 源码检查/解包"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
