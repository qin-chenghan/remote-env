#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(移动)**。litehost_perf 从 /home/qch/env 挪到 /home/qch/scripts；zip 留 env。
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

  echo
  echo "===== 1. 当前状态 ====="
  ls -ld /home/qch/env/litehost_perf /home/qch/scripts /home/qch/scripts/litehost_perf 2>&1

  echo
  echo "===== 2. 移动 ====="
  mkdir -p /home/qch/scripts
  if [ -d /home/qch/env/litehost_perf ]; then
    if [ -e /home/qch/scripts/litehost_perf ]; then
      echo "目标已存在，先看是否同名冲突"; ls -ld /home/qch/scripts/litehost_perf
    fi
    mv /home/qch/env/litehost_perf /home/qch/scripts/litehost_perf && echo "moved OK"
  else
    echo "env 下无 litehost_perf"
  fi

  echo
  echo "===== 3. 结果 ====="
  ls -ld /home/qch/env/litehost_perf 2>&1 || true
  ls -la /home/qch/scripts/litehost_perf | head -12
  ls -lh /home/qch/env/litehost_perf.zip 2>&1
  echo "-- 关键脚本 --"
  ls -l /home/qch/scripts/litehost_perf/vllmBench_lite.sh /home/qch/scripts/litehost_perf/lhctl.py 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
