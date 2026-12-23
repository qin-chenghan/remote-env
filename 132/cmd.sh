#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入。A+B 内核优化：构建优化版、数值对比、4/32 线程 perf。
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
  echo "### script: 132 A+B 内核优化测试"
  echo

  echo "== 1. 部署脚本 =="
  cp -f "$SRC/x86_opt.cpp" "$SRC/ab_bench.sh" "$SRC/cpu_only_bench.py" "$WORK/"
  chmod +x "$WORK/ab_bench.sh"
  ls -la "$WORK"/x86_opt.cpp "$WORK"/ab_bench.sh

  echo
  echo "== 2. 容器内运行 =="
  timeout 1800 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && bash ab_bench.sh' 2>&1
  echo "bench_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：A+B 测试"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
