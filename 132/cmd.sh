#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入。A5（A2+修正 scale 位构造）与 A6（A3+修正 scale）测试。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 A5/A6 内核变体测试"
  echo

  echo "== 1. 部署脚本 =="
  cp -f "$SRC/x86_a5.cpp" "$SRC/x86_a6.cpp" "$SRC/ab_bench.sh" "$SRC/cpu_only_bench.py" "$WORK/"
  chmod +x "$WORK/ab_bench.sh"

  echo
  echo "== 2. A5 =="
  timeout 1800 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && bash ab_bench.sh a5 x86_a5.cpp' 2>&1
  echo "a5_rc=${PIPESTATUS[0]}"

  echo
  echo "== 3. A6 =="
  timeout 1800 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && bash ab_bench.sh a6 x86_a6.cpp' 2>&1
  echo "a6_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：A5/A6"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
