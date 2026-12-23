#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入。CPU-only 构建 cpu_moe_compute plain _kernels + smoke + 4/32 线程 perf。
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
  echo "### script: 132 CPU-only cpu_moe_compute bench（plain build + smoke + perf）"
  echo

  echo "== 1. 部署脚本 =="
  mkdir -p "$WORK"
  cp -f "$SRC/cpu_only_bench.py" "$SRC/cpu_only_bench.sh" "$WORK/"
  chmod +x "$WORK/cpu_only_bench.sh"
  ls -la "$WORK"/cpu_only_bench.*

  echo
  echo "== 2. 容器内构建 + 运行 =="
  timeout 1800 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && bash cpu_only_bench.sh' 2>&1
  echo "bench_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：CPU-only bench"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
