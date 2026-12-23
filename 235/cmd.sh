#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 G1 业务采集进度 + gcda 落盘情况。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PGO=/home/qch/pgo

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：G1 业务采集进度"
  echo

  echo "===== 1. 进程 ====="
  docker exec $CT bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -4" || echo "无进程（可能已结束）"

  echo
  echo "===== 2. 采集日志 ====="
  docker exec $CT bash -lc "tail -20 $PGO/prof/run/pgo_train.log 2>/dev/null"

  echo
  echo "===== 3. 结果 json ====="
  docker exec $CT bash -lc "ls -la $PGO/prof/run/vllmBench/pgo-train/*.json 2>/dev/null; cat $PGO/prof/run/vllmBench/pgo-train/summary.csv 2>/dev/null | tail -3"

  echo
  echo "===== 4. gcda 落盘 ====="
  docker exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    echo \"size: \$(du -sh $PGO/prof/gcda 2>/dev/null | cut -f1)\"
    find $PGO/prof/gcda -name 'ceval.gcda' 2>/dev/null | head -2
    find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | head -3
  "

  echo
  echo "### 完成：G1 采集进度"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
