#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 opt 9case 正式采集（后台）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
L=$D/opt_run.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：192 opt 9case 正式采集"

  echo
  echo "===== 1. 前置 ====="
  docker exec "$CT" bash -lc 'ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"'
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench|api_server' | grep -v pgrep | head -3 || echo 无残留"
  echo "-- 清旧 opt 冒烟目录 --"
  rm -rf "$D"/vllmBench/opt-smoke_* 2>/dev/null
  rm -f "$D/cases_opt_smoke.txt"

  echo
  echo "===== 2. 后台启动 9case ====="
  TID="1217-opt_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TID"
  : > "$L"
  docker exec -d "$CT" bash -lc "cd $D && TEST_ID=$TID bash ./vllmBench_lite_opt.sh > $L 2>&1"
  sleep 12
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_opt|api_server' | head -4"
  echo "-- 日志头 --"
  tail -15 "$L" 2>/dev/null

  echo
  echo "===== 3. 查询方式 ====="
  echo "进度: docker exec $CT bash -lc 'tail -f $L'"
  echo "结果: $D/vllmBench/$TID/"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
