#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。前台等 203 G1 采集结束（最多 900s）并确认 gcda。
#   （按日志里的完成标记判断，不用 ps/grep 自匹配）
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
  echo "### 只读：等 203 G1 采集结束（前台）"
  echo

  echo "===== 1. 轮询完成标记（最多 900s，每 10s） ====="
  for i in $(seq 1 90); do
    if $DOLD exec $CT bash -lc "grep -q '全部完成' $PGO/prof/pgo_train.log 2>/dev/null"; then
      echo "采集完成（日志含 '全部完成', i=$i）"; break
    fi
    if $DOLD exec $CT bash -lc "[ -f $PGO/prof/run/pgo-train/summary.csv ] && [ -f $PGO/prof/run/pgo-train/bs8_in128_out128.json ]"; then
      echo "采集完成（summary.csv + json 已生成, i=$i）"; break
    fi
    sleep 10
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
