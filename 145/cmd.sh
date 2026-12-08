#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。分析 145 上的 torch trace_view.json：
#       清单 + 事件类别/名称分布 + kernel 热点 TopN + 流/线程分布。
#       不改动任何文件，不上传。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TRACE=/home/qch/tools/remote-env/145/tmp/trace_view.json

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  echo
  echo "== 定位 trace =="
  ls -la "$TRACE" 2>&1 || true
  ls -la /home/qch/tools/remote-env/145/tmp/ 2>&1 | tail -20
  command -v zstd gzip jq 2>&1

  echo
  echo "== python =="
  for p in python3 /usr/bin/python3; do
    command -v "$p" && "$p" -V && break
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
