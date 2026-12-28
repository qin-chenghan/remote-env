#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。为 moe-offload CPU 内核探测本机 CPU 能力：
#   Flags 里是否有 bf16 / asimddp / sve / sve2 / svebf16；内核需要 armv8.2+fp16+dotprod+bf16
#   （arm.cpp 硬要求 BF16，否则 moe.hpp:138 抛错）；SVE256 路径需 SVE2+SVEBF16+VL=32。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  echo "== 1. 宿主 CPU =="
  uname -m
  grep -m1 "Model name" /proc/cpuinfo
  echo "Flags(bits):"
  grep -m1 "^Features" /proc/cpuinfo | tr ' ' '\n' | grep -iE "bf16|fp16|asimddp|sve|i8mm|sha3|atomics" | sort | tr '\n' ' '; echo
  echo "SVE VL: $(cat /proc/sys/abi/sve_default_vector_length 2>/dev/null || echo n/a)"

  echo
  echo "== 2. 容器 fusionv1 内 CPU 视图（/proc/cpuinfo 同宿主） =="
  timeout 30 docker exec fusionv1 bash -lc 'uname -m; grep -m1 "^Features" /proc/cpuinfo | tr " " "\n" | grep -iE "bf16|asimddp|sve" | sort | tr "\n" " "; echo' 2>&1 | head -5

  echo
  echo "== 3. 工具链是否支持 -march=armv8.2-a+fp16+dotprod+bf16 / sve2 =="
  g++ --version | head -1
  echo 'int main(){}' > /tmp/t.cpp
  g++ -march=armv8.2-a+fp16+dotprod+bf16 -c /tmp/t.cpp -o /tmp/t.o 2>&1 | head -3 && echo "bf16 compile ok"
  g++ -march=armv8.5-a+sve2+bf16 -msve-vector-bits=256 -c /tmp/t.cpp -o /tmp/t2.o 2>&1 | head -3 && echo "sve2 compile ok"
  rm -f /tmp/t.cpp /tmp/t.o /tmp/t2.o

  echo
  echo "### 完成：145 CPU 能力探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
