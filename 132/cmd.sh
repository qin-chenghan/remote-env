#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。反汇编 project<1>（地址 0x567b0-0x57090）。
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

  echo "== 1. project<1> 完整反汇编 =="
  objdump -d -C --no-show-raw-insn --start-address=0x567b0 --stop-address=0x57090 "$SO" 2>&1 | head -260

  echo
  echo "== 2. 指令计数（project<1> 区间内） =="
  objdump -d --no-show-raw-insn --start-address=0x567b0 --stop-address=0x57090 "$SO" 2>/dev/null | awk 'NF>=2 && $1 ~ /^[0-9a-f]+:$/ {print $2}' | sort | uniq -c | sort -rn | head -40

  echo
  echo "== 3. call 目标 =="
  objdump -d -C --no-show-raw-insn --start-address=0x567b0 --stop-address=0x57090 "$SO" 2>/dev/null | grep -E "call" | head -20

  echo
  echo "### 完成：反汇编"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
