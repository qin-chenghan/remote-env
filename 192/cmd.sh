#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。把 /home/qch/env/litehost_perf 挪到 /home/qch/scripts/litehost_perf。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：挪 litehost_perf -> /home/qch/scripts/"

  mkdir -p /home/qch/scripts
  if [ -d /home/qch/env/litehost_perf ]; then
    if [ -e /home/qch/scripts/litehost_perf ]; then
      echo "ERROR: /home/qch/scripts/litehost_perf 已存在，需人工确认后处理"
      ls -ld /home/qch/scripts/litehost_perf
      exit 3
    fi
    mv /home/qch/env/litehost_perf /home/qch/scripts/litehost_perf && echo "moved OK"
  else
    echo "env 下无 litehost_perf（可能已挪过）"
  fi
  echo
  ls -ld /home/qch/scripts/litehost_perf 2>&1
  ls -l /home/qch/scripts/litehost_perf/vllmBench_lite.sh 2>&1
  echo "-- env 里是否还有残留 --"
  ls -ld /home/qch/env/litehost_perf 2>&1 || true
  ls -lh /home/qch/env/litehost_perf.zip 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
