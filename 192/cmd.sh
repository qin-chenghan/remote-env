#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(单 case 冒烟)**。只跑 128/128 确认所有优化点使能（不跑 9 case）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
L=$D/opt_smoke.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：opt 单 case 128/128 冒烟"

  echo
  echo "===== 1. 前置：端口/GPU 空闲 ====="
  docker exec "$CT" bash -lc 'ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"'
  echo "-- 进程 --"; docker exec "$CT" bash -lc "pgrep -af 'vllm|api_server' | head -3 || echo 无"

  echo
  echo "===== 2. 清旧冒烟目录 + 起 128/128 单 case ====="
  printf '128 128\n' > "$D/cases_opt_smoke.txt"
  rm -rf "$D"/vllmBench/opt-smoke_* 2>/dev/null
  TID="opt-smoke_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TID"
  : > "$L"
  docker exec -d "$CT" bash -lc "cd $D && TEST_ID=$TID CASES_FILE=$D/cases_opt_smoke.txt CASE_INTERVAL=10 bash ./vllmBench_lite_opt.sh > $L 2>&1"
  sleep 75
  echo "-- 进程 --"; docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_opt|api_server' | head -4"
  echo "-- 日志 --"; tail -20 "$L" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
