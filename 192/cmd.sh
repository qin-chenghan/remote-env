#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方标记区间。
# 本次：**只读**。等 V1 反馈编译完成（最多 8min），并报状态。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
L=/home/qch/scripts/pgo-build/pgo_v1_build.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等 V1 构建完成"

  echo
  echo "===== 1. 等待（最多 480s）====="
  done_flag=0
  for i in $(seq 1 48); do
    if grep -q 'V1 DONE' "$L" 2>/dev/null; then done_flag=1; break; fi
    if ! docker exec "$CT" bash -lc "pgrep -f pgo_v1_build >/dev/null" 2>/dev/null; then echo "进程已退出"; break; fi
    sleep 10
  done
  echo "done_flag=$done_flag ($(date -u +%H:%M:%S))"

  echo
  echo "===== 2. V1 构建日志尾 ====="
  tail -20 "$L" 2>/dev/null

  echo
  echo "===== 3. 产物 ====="
  docker exec "$CT" bash -lc '
    ls -l /opt/cpython-vllm/V1/bin/python3.11 2>/dev/null || echo "V1 python 未装"
    ls -l /opt/cpython-vllm/V1/lib/libpython3.11.so.1.0 2>/dev/null || echo "V1 libpython 未装"
    /opt/cpython-vllm/V1/bin/python3.11 -V 2>/dev/null
  '

  echo
  echo "===== 4. make/install 日志尾 ====="
  docker exec "$CT" bash -lc 'tail -5 /pgo/v1_make.log 2>/dev/null; echo ---; tail -5 /pgo/v1_install.log 2>/dev/null'

  echo
  echo "===== 5. 错误 grep ====="
  grep -nE 'Error|error:|Traceback|FAILED|No such|not found' "$L" 2>/dev/null | tail -5
  docker exec "$CT" bash -lc 'grep -nE "Error|error:|FAILED" /pgo/v1_make.log 2>/dev/null | tail -3'

  echo
  echo "===== 6. 进程 ====="
  docker exec "$CT" bash -lc "pgrep -af 'configure|make|gcc|pgo_v1' | head -4"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
