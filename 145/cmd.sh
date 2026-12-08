#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。取 145 上 /home/qch/docs/trace/timeline.sh 全文，
#       以及同目录下相关文件清单与 vllm/torch_npu 版本。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  echo
  echo "== 目录 =="
  ls -la /home/qch/docs/trace/ 2>&1

  echo
  echo "== timeline.sh 全文 =="
  cat /home/qch/docs/trace/timeline.sh 2>&1
  echo "===== EOF timeline.sh ====="

  echo
  echo "== 其他 .sh =="
  for f in /home/qch/docs/trace/*.sh; do
    [ -f "$f" ] || continue
    [ "$f" = /home/qch/docs/trace/timeline.sh ] && continue
    echo
    echo "===== FILE: $f ====="
    cat "$f"
    echo "===== EOF ====="
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
