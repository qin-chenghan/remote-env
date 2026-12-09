#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。上一轮服务没起来（720s 未就绪），查原因。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 查服务未就绪的原因（只读）"

  echo
  echo "== 1. 进程状态 =="
  docker exec "$CT" bash -lc 'ps -ef | grep "[v]llm.entrypoints" | head -3; echo "---"; ps -ef | grep -c "[v]llm.entrypoints"' 2>&1

  echo
  echo "== 2. 服务日志尾部（转文本）=="
  docker exec "$CT" bash -lc 'tail -60 /home/qch/vllm_serve.log | strings | tail -50' 2>&1

  echo
  echo "== 3. 日志里的异常 =="
  docker exec "$CT" bash -lc 'strings /home/qch/vllm_serve.log | grep -iE "traceback|error|exception|failed|abort|raise" | tail -20' 2>&1

  echo
  echo "== 4. litehost 相关 =="
  docker exec "$CT" bash -lc 'strings /home/qch/vllm_serve.log | grep -iE "litehost|RTLD|preload" | tail -10' 2>&1

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
