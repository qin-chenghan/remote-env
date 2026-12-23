#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**轻量**。base 运行期间：解包已上传的 mimalloc v3.6.1 源码（不编译），确认可构建；查看 base 进度。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
MK=$H/plugins/mimalloc
PAY="$DIR/opt_payload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 轻量：解包 mimalloc v3.6.1 源码（不编译）"
  echo

  echo "===== 1. base 进度 ====="
  tail -3 $H/scripts/litehost_perf/base_run.log 2>/dev/null

  echo
  echo "===== 2. mimalloc 源码包 ====="
  ls -la "$PAY/mimalloc-3.6.1.tar.gz"
  sha256sum "$PAY/mimalloc-3.6.1.tar.gz"
  mkdir -p "$MK"
  cp -f "$PAY/mimalloc-3.6.1.tar.gz" "$MK/"
  tar tzf "$MK/mimalloc-3.6.1.tar.gz" 2>&1 | head -3
  tar xzf "$MK/mimalloc-3.6.1.tar.gz" -C "$MK" && echo "extracted"
  ls "$MK/mimalloc-3.6.1" | head -10
  test -f "$MK/mimalloc-3.6.1/CMakeLists.txt" && echo "CMakeLists.txt OK"
  test -f "$MK/mimalloc-3.6.1/src/static.c" && echo "src/static.c OK"

  echo
  echo "### 完成：mimalloc 源码就位（待 base 结束后编译）"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
