#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。Qwen maxbs 每轮 bench 全部 Failed（1325/1325、2500/2500）：
#   看 bench.log 里的报错、server.log 里的报错（4xx/5xx/异常）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：bench 全失败原因"
  echo

  for d in probe iter1 final; do
    echo "===== $d bench.log 尾部 60 行 ====="
    tail -60 "/home/qch/qwen_maxbs/logs/$d/bench.log" 2>/dev/null
    echo "----- $d server.log 错误行 -----"
    grep -n -iE 'error|exception|traceback|500|400|bad request|failed|Traceback' "/home/qch/qwen_maxbs/logs/$d/server.log" 2>/dev/null | tail -20
    echo "----- $d server.log 尾部 30 行 -----"
    tail -30 "/home/qch/qwen_maxbs/logs/$d/server.log" 2>/dev/null
    echo
  done
  echo "===== results json ====="
  cat /home/qch/qwen_maxbs/results/final.json 2>/dev/null
  echo
  echo "### 完成：bench 失败原因"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
