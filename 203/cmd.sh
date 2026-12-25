#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 203 串行链进度（链日志尾、各阶段结果目录、当前进程）。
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
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 串行链进度"
  echo

  echo "===== 1. 链日志 ====="
  L=$($DOLD exec $CT bash -lc "ls -t $P/chain_203_*.log 2>/dev/null | head -1" | tr -d '\r')
  echo "log=$L"
  $DOLD exec $CT bash -lc "grep -E 'START|END|chain' $L 2>/dev/null | tail -12; echo '-- tail --'; tail -12 $L 2>/dev/null"

  echo
  echo "===== 2. 结果目录 ====="
  $DOLD exec $CT bash -lc "ls -lt $P/vllmBench-final/ 2>/dev/null | head -8"
  echo "-- 各目录 json 数 / summary --"
  $DOLD exec $CT bash -lc "
    for d in $P/vllmBench-final/opt-smoke_* $P/vllmBench-final/1225-*; do
      [ -d \"\$d\" ] || continue
      echo \"\$(basename \$d): json=\$(ls \$d/bs8_*.json 2>/dev/null | wc -l) summary=\$([ -f \$d/summary.csv ] && wc -l < \$d/summary.csv || echo 0)\"
    done
  "

  echo
  echo "===== 3. 进程 ====="
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'chain_203|vllmBench_lite|api_server' | grep -v grep | head -3" || echo "无进程"

  echo
  echo "===== 4. opt-smoke 生效证据（若已有 server.log） ====="
  D=$($DOLD exec $CT bash -lc "ls -dt $P/vllmBench-final/opt-smoke_* 2>/dev/null | head -1" | tr -d '\r')
  $DOLD exec $CT bash -lc "
    [ -f $D/logs/server.log ] && grep -cE 'PREFILL_FUSE plugin enabled|QKKV_FUSE plugin enabled|Compact token graph status=ready|Host opt modes=' $D/logs/server.log
    [ -d $D/hugetext ] && ls $D/hugetext 2>/dev/null | wc -l
  " 2>&1 | tail -3

  echo
  echo "### 完成：203 串行链进度"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
