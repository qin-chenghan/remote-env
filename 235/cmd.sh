#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。G1 采集已完成（17:34:46，218 gcda 2.0M），后台启动 V1 反馈编译。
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
  echo "### 写入：启动 V1 反馈编译"
  echo

  echo "===== 1. 采集产物确认 ====="
  docker exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    echo \"size: \$(du -sh $PGO/prof/gcda 2>/dev/null | cut -f1)\"
    find $PGO/prof/gcda -name 'ceval.gcda' 2>/dev/null | head -1
    find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | head -3
  "

  echo
  echo "===== 2. 确认无残留采集进程（不误判自身） ====="
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'api_server|vllmBench_lite_base' | grep -v grep | head -3" || true

  echo
  echo "===== 3. 后台启动 V1 反馈编译 ====="
  docker exec -d $CT bash -lc "
    export JOBS=\$(nproc)
    nohup bash $PGO/pgo_v1_build.sh > $PGO/pgo_v1_build.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'configure|make|gcc|pgo_v1' | grep -v grep | head -5"
  echo "-- 日志头 --"
  docker exec $CT bash -lc "tail -15 $PGO/pgo_v1_build.log 2>/dev/null"

  echo
  echo "### 完成：V1 反馈编译已启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
