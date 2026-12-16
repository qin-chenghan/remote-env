#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 vllmBench 下数据来源（是否 zip 自带）+ 冒烟进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：vllmBench 数据来源 + 冒烟进度"

  echo
  echo "===== 1. vllmBench 目录清单（时间/大小）====="
  ls -la --time-style=long-iso "$D/vllmBench" 2>/dev/null | head -30
  echo "-- 总数与总大小 --"
  ls -1 "$D/vllmBench" 2>/dev/null | wc -l
  du -sh "$D/vllmBench" 2>/dev/null

  echo
  echo "===== 2. 这些是否来自 zip（zip 清单里有没有 vllmBench）====="
  unzip -l /home/qch/env/litehost_perf.zip 2>/dev/null | grep -iE 'vllmBench/' | head -15
  echo "-- zip 里 vllmBench 条目数 --"
  unzip -l /home/qch/env/litehost_perf.zip 2>/dev/null | grep -ciE 'vllmBench/'

  echo
  echo "===== 3. 样例目录时间戳（确认是别人的历史）====="
  for d in $(ls -d "$D"/vllmBench/*/ 2>/dev/null | head -5); do
    echo "-- $d --"; stat -c '%y' "$d" 2>/dev/null; ls "$d" 2>/dev/null | head -4
  done

  echo
  echo "===== 4. 冒烟进度（最新 smoke-base 目录）====="
  latest=$(ls -dt "$D"/vllmBench/smoke-base_* 2>/dev/null | head -1); echo "latest=$latest"
  echo "-- 冒烟主日志尾 --"; tail -20 "$D/smoke_base.log" 2>/dev/null
  echo "-- 服务日志尾 --"; tail -10 "$latest/logs/server.log" 2>/dev/null
  echo "-- 进程 --"; docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -5"
  echo "-- case json 有没有出来 --"; ls -l "$latest"/*.json 2>/dev/null | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
