#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。等 G1 采集结束（轮询最多 600s）→ 确认 gcda → 后台启动 V1 反馈编译（-fprofile-use + LTO）。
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
  echo "### 写入：等 G1 采集结束 + 启动 V1 反馈编译"
  echo

  echo "===== 1. 轮询 G1 采集结束（最多 600s） ====="
  for i in $(seq 1 60); do
    n=$(docker exec $CT bash -lc "pgrep -f 'vllmBench_lite_base|api_server' | wc -l" 2>/dev/null | tr -d ' ')
    if [ "$n" = "0" ]; then echo "采集结束 (i=$i)"; break; fi
    sleep 10
  done
  echo "-- 采集日志尾 --"
  docker exec $CT bash -lc "tail -10 $PGO/prof/run/pgo_train.log 2>/dev/null"
  echo "-- 结果 --"
  docker exec $CT bash -lc "ls -la $PGO/prof/run/vllmBench/pgo-train/bs8_*.json 2>/dev/null; tail -2 $PGO/prof/run/vllmBench/pgo-train/summary.csv 2>/dev/null"
  echo "-- gcda --"
  docker exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    echo \"size: \$(du -sh $PGO/prof/gcda 2>/dev/null | cut -f1)\"
    find $PGO/prof/gcda -name 'ceval.gcda' 2>/dev/null | head -1
  "

  echo
  echo "===== 2. 启动 V1 反馈编译（后台） ====="
  docker exec -d $CT bash -lc "
    export JOBS=\$(nproc)
    nohup bash $PGO/pgo_v1_build.sh > $PGO/pgo_v1_build.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  docker exec $CT bash -lc "pgrep -af 'configure|make|gcc|pgo_v1' | head -5"
  echo "-- 日志头 --"
  docker exec $CT bash -lc "tail -12 $PGO/pgo_v1_build.log 2>/dev/null"

  echo
  echo "### 完成：V1 反馈编译已启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
