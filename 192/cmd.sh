#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方标记区间。
# 本次：**只读**。查 G1 构建是否完成（一行状态）。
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

  echo
  echo "===== 一行状态 ====="
  if grep -q 'G1 DONE' "$L" 2>/dev/null; then
    echo "状态: DONE ✅"
  elif docker exec "$CT" bash -lc "pgrep -f pgo_g1_build >/dev/null" 2>/dev/null; then
    echo "状态: RUNNING"
  else
    echo "状态: 进程已不在但没看到 G1 DONE —— 可能出错"
  fi
  echo "-- 构建日志尾 --"
  tail -12 "$L" 2>/dev/null
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'pgo_g1_build|make ' | grep -v pgrep | head -3"
  echo "-- 产物 --"
  docker exec "$CT" bash -lc 'ls -l /opt/cpython-vllm/G1/bin/python3.11 2>/dev/null; ls -l /opt/cpython-vllm/G1/lib/libpython3.11.so.1.0 2>/dev/null || echo "未装好"; tail -3 /pgo/g1_install.log 2>/dev/null'
  echo "-- 错误 grep --"
  grep -nE 'Error|error:|Traceback|FAILED|No such' "$L" 2>/dev/null | tail -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
