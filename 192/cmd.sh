#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 G1(PGO 插桩) 构建进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
L=/home/qch/pgo_g1_build.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：G1 构建进度"

  echo
  echo "===== 1. 进程 ====="
  docker exec "$CT" bash -lc "pgrep -af 'pgo_g1_build|configure|make|gcc' | grep -v pgrep | head -6"

  echo
  echo "===== 2. 构建日志 ====="
  tail -25 "$L" 2>/dev/null

  echo
  echo "===== 3. make/install 日志尾部 ====="
  docker exec "$CT" bash -lc 'tail -6 /pgo/g1_make.log 2>/dev/null; echo ---; tail -6 /pgo/g1_install.log 2>/dev/null'

  echo
  echo "===== 4. 产物状态 ====="
  docker exec "$CT" bash -lc '
    ls -l /opt/cpython-vllm/G1/bin/python3.11 2>/dev/null || echo "G1 python 未装"
    ls -l /opt/cpython-vllm/G1/lib/libpython3.11.so.1.0 2>/dev/null || echo "libpython 未装"
  '
  echo "-- /pgo 占用 --"; docker exec "$CT" bash -lc 'df -h /pgo | tail -1; du -sh /pgo/g1 2>/dev/null'

  echo
  echo "===== 5. 完成标志 ====="
  grep -E 'G1 DONE|Error|error:|FAILED' "$L" 2>/dev/null | tail -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
