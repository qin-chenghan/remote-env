#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。诊断 G1 采集是否卡住：进程、CPU、日志尾、请求进度、服务器日志错误。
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
  echo "### 只读：G1 采集是否卡住诊断"
  echo

  echo "===== 1. 进程与 CPU ====="
  docker exec $CT bash -lc "ps -eo pid,ppid,stat,pcpu,etime,cmd | grep -E 'vllmBench_lite_base|api_server|bench_driver|vllm.entrypoints' | grep -v grep | head -10"
  echo "-- 进程数 --"
  docker exec $CT bash -lc "pgrep -f 'vllmBench_lite_base|api_server' | wc -l"
  echo "-- 负载 / GPU --"
  uptime
  ixsmi 2>/dev/null | grep -E "MiB /|GPU " | head -10

  echo
  echo "===== 2. 采集日志尾 ====="
  docker exec $CT bash -lc "tail -25 $PGO/prof/run/pgo_train.log 2>/dev/null"
  echo "-- bench 日志 --"
  docker exec $CT bash -lc "ls -la $PGO/prof/run/vllmBench/pgo-train/logs/ 2>/dev/null; tail -5 $PGO/prof/run/vllmBench/pgo-train/logs/bench_*.log 2>/dev/null | tail -15"

  echo
  echo "===== 3. server.log 错误与进度 ====="
  docker exec $CT bash -lc "
    grep -nE 'ERROR|Traceback|Exception|CUDA error|out of memory' $PGO/prof/run/vllmBench/pgo-train/logs/server.log 2>/dev/null | tail -10
    echo '-- server.log 尾 8 行 --'
    tail -8 $PGO/prof/run/vllmBench/pgo-train/logs/server.log 2>/dev/null
    echo '-- 文件大小 / 时间 --'
    ls -la $PGO/prof/run/vllmBench/pgo-train/logs/server.log
  "

  echo
  echo "===== 4. 结果目录 ====="
  docker exec $CT bash -lc "ls -la $PGO/prof/run/vllmBench/pgo-train/ 2>/dev/null"

  echo
  echo "===== 5. gcda 数（是否还在增长） ====="
  docker exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    echo \"size: \$(du -sh $PGO/prof/gcda 2>/dev/null | cut -f1)\"
  "
  sleep 10
  docker exec $CT bash -lc "
    echo \"gcda count after 10s: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
  "

  echo
  echo "### 完成：G1 采集诊断"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
