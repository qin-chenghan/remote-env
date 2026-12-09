#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。上一轮正则没匹配到方法体（缩进层级不同），改用行号直接取。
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
  echo "### script: 取 NPUWorker.execute_model 源码（按行号）"

  echo
  echo "== 605-720 行 =="
  docker exec "$CT" bash -lc 'sed -n "605,720p" /vllm-workspace/vllm-ascend/vllm_ascend/worker/worker.py' 2>&1

  echo
  echo "== execute_model 的起止行号 =="
  docker exec "$CT" bash -lc 'awk "NR>=600 && NR<=780 && /^    def /{print NR\": \"\$0}" /vllm-workspace/vllm-ascend/vllm_ascend/worker/worker.py' 2>&1

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
