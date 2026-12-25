#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查看串行链 opt 冒烟失败原因（链日志全文 + 结果目录 + 服务日志）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 opt 冒烟失败诊断"
  echo

  echo "===== 1. 最新链日志全文 ====="
  $DOLD exec $CT bash -lc "ls -t $P/chain_203_*.log 2>/dev/null | head -1 | xargs -r cat" 2>&1 | tail -80

  echo
  echo "===== 2. vllmBench-final 目录 ====="
  $DOLD exec $CT bash -lc "ls -lt $P/vllmBench-final/ 2>/dev/null | head -8"

  echo
  echo "===== 3. opt-smoke 结果目录与 server.log ====="
  D=$($DOLD exec $CT bash -lc "ls -dt $P/vllmBench-final/opt-smoke_* 2>/dev/null | head -1" | tr -d '\r')
  echo "dir=$D"
  $DOLD exec $CT bash -lc "
    ls -la $D 2>/dev/null | head -10
    echo '-- server.log 尾 40 行 --'
    tail -40 $D/logs/server.log 2>/dev/null
    echo '-- server.log 中 ERROR/Traceback --'
    grep -nE 'ERROR|Traceback|Error|Exception' $D/logs/server.log 2>/dev/null | tail -15
  " 2>&1 | tail -70

  echo
  echo "===== 4. 进程与 nphup 日志 ====="
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'vllmBench|api_server|chain_203' | grep -v grep | head -4" || echo "无进程"
  $DOLD exec $CT bash -lc "tail -15 $P/chain_203_nohup.log 2>/dev/null"

  echo
  echo "### 完成：203 opt 冒烟失败诊断"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
