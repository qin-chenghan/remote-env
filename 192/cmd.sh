#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(拉原版 zip 到 192)**。从 184 拉 litehost_perf.zip（2.7M, md5 75dc5022），解压，dump 原版 vllmBench_lite.sh。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H184=141.61.11.184
DST=/home/qch/env
ZIP=$DST/litehost_perf.zip

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：192 从 184 拉 litehost_perf.zip（原版）"

  echo
  echo "===== 1. scp 从 184 拉 ====="
  scp -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
      root@$H184:/home/z30059427/litehost_perf.zip "$ZIP" 2>&1 | tail -3
  ls -lh "$ZIP"
  md5sum "$ZIP"

  echo
  echo "===== 2. 解压 ====="
  rm -rf "$DST/litehost_perf"
  unzip -q -o "$ZIP" -d "$DST" 2>&1 | tail -2
  ls -la "$DST/litehost_perf" | head -30

  echo
  echo "===== 3. 原版 vllmBench_lite.sh 头部信息 ====="
  ls -l "$DST/litehost_perf/vllmBench_lite.sh"
  echo '---BEGIN ORIG vllmBench_lite.sh---'
  cat "$DST/litehost_perf/vllmBench_lite.sh"
  echo '---END ORIG vllmBench_lite.sh---'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
