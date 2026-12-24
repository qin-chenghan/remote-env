#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。等 203 G1 采集结束（最多 600s）并确认 gcda。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
PGO=/home/qch/pgo

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等 203 G1 采集结束"
  echo

  echo "===== 1. 轮询采集结束（最多 600s） ====="
  for i in $(seq 1 40); do
    n=$($DOLD exec $CT bash -lc "ps -eo cmd | grep -E '^/bin/bash ./vllmBench_lite|^bash ./vllmBench_lite|api_server' | grep -v grep | wc -l" 2>/dev/null | tr -d ' ')
    if [ "${n:-0}" = "0" ]; then echo "采集结束 (i=$i)"; break; fi
    sleep 15
  done

  echo
  echo "===== 2. 采集日志尾 ====="
  $DOLD exec $CT bash -lc "tail -15 $PGO/prof/pgo_train.log 2>/dev/null"

  echo
  echo "===== 3. 结果 ====="
  $DOLD exec $CT bash -lc "ls -la $PGO/prof/run/pgo-train/bs8_*.json 2>/dev/null; tail -3 $PGO/prof/run/pgo-train/summary.csv 2>/dev/null"

  echo
  echo "===== 4. gcda ====="
  $DOLD exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    echo \"size: \$(du -sh $PGO/prof/gcda 2>/dev/null | cut -f1)\"
    find $PGO/prof/gcda -name 'ceval.gcda' 2>/dev/null | head -1
  "

  echo
  echo "### 完成：203 G1 采集结束确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
