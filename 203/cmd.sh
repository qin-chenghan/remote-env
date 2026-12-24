#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查看 203 G1 采集进度与 gcda 落盘。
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
  echo "### 只读：203 G1 采集进度"
  echo

  echo "===== 1. 进程 ====="
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'vllmBench_lite|api_server' | grep -v grep | head -4" || echo "无进程（可能已结束）"
  echo "-- GPU --"
  ixsmi 2>/dev/null | grep -E "MiB /" | head -4

  echo
  echo "===== 2. 采集日志 ====="
  $DOLD exec $CT bash -lc "tail -12 $PGO/prof/pgo_train.log 2>/dev/null"

  echo
  echo "===== 3. 结果 json / summary ====="
  $DOLD exec $CT bash -lc "ls -la $PGO/prof/run/pgo-train/*.json 2>/dev/null; tail -3 $PGO/prof/run/pgo-train/summary.csv 2>/dev/null"

  echo
  echo "===== 4. gcda 落盘 ====="
  $DOLD exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    echo \"size: \$(du -sh $PGO/prof/gcda 2>/dev/null | cut -f1)\"
    find $PGO/prof/gcda -name 'ceval.gcda' 2>/dev/null | head -2
    find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | head -2
  "

  echo
  echo "### 完成：203 G1 采集进度"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
