#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。反汇编 project<1>/decode 看当前内层循环指令数与是否有 libm 调用。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SO="$WORK/work_cpu_only/package/cpu_moe_compute/_kernels.cpython-311-x86_64-linux-gnu.so"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 只读反汇编 project<1>"
  echo

  echo "== 1. symbols =="
  nm -C "$SO" 2>/dev/null | grep -i "project" | head -20

  echo
  echo "== 2. disasm project<1> (first 200 lines) =="
  objdump -d -C --no-show-raw-insn "$SO" 2>/dev/null | awk '/<kt_nz::simd::project<1>/{f=1} f{print} f&&/^$/{exit}' | head -220

  echo
  echo "== 3. calls inside project<1> =="
  objdump -d -C --no-show-raw-insn "$SO" 2>/dev/null | awk '/<kt_nz::simd::project<1>/{f=1} f{print} f&&/^$/{exit}' | grep -E "call|ldexp|scalbn" | head -20

  echo
  echo "### 完成：反汇编"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
