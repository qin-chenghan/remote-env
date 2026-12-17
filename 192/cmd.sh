#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方标记区间。
# 本次：**只读**。等 G1 profile 采集完成(最多 6min)，报告 gcda + 结果。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等采集完成"

  echo
  echo "===== 1. 等待完成（最多 360s）====="
  done_flag=0
  for i in $(seq 1 36); do
    if docker exec "$CT" bash -lc 'grep -q "全部完成" /pgo/prof/capture.log 2>/dev/null'; then
      done_flag=1; break
    fi
    if ! docker exec "$CT" bash -lc "pgrep -f vllmBench_lite_base >/dev/null"; then
      echo "进程已退出"; break
    fi
    sleep 10
  done
  echo "done_flag=$done_flag ($(date -u +%H:%M:%S))"

  echo
  echo "===== 2. 采集日志尾 ====="
  docker exec "$CT" bash -lc 'tail -12 /pgo/prof/capture.log 2>/dev/null'

  echo
  echo "===== 3. 结果 json ====="
  docker exec "$CT" bash -lc 'ls -l /pgo/prof/run/pgo-train/*.json 2>/dev/null; cat /pgo/prof/run/pgo-train/bs8_in128_out128.json 2>/dev/null'

  echo
  echo "===== 4. gcda 落盘汇总 ====="
  docker exec "$CT" bash -lc '
    echo "gcda count: $(find /pgo/prof/gcda -name "*.gcda" 2>/dev/null | wc -l)"
    echo "total size: $(du -sh /pgo/prof/gcda 2>/dev/null | cut -f1)"
    echo "gcda in obj: $(find /pgo/g1/obj -name "*.gcda" 2>/dev/null | wc -l)"
    echo "-- 顶层分布 --"; find /pgo/prof/gcda -maxdepth 4 -type d 2>/dev/null | head -10
  '

  echo
  echo "===== 5. 进程 ====="
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | grep -v pgrep | head -3"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
