#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 G1 profile 采集进度 + gcda 落盘情况。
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
  echo "### 只读：G1 profile 采集进度"

  echo
  echo "===== 1. 进程 ====="
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | grep -v pgrep | head -4"

  echo
  echo "===== 2. 采集日志 ====="
  docker exec "$CT" bash -lc 'tail -15 /pgo/prof/capture.log 2>/dev/null'

  echo
  echo "===== 3. gcda 落盘情况 ====="
  docker exec "$CT" bash -lc '
    echo "gcda under /pgo/prof/gcda: $(find /pgo/prof/gcda -name "*.gcda" 2>/dev/null | wc -l)"
    find /pgo/prof/gcda -name "*.gcda" 2>/dev/null | head -3
    echo "total size: $(du -sh /pgo/prof/gcda 2>/dev/null | cut -f1)"
    echo "gcda in /pgo/g1/obj: $(find /pgo/g1/obj -name "*.gcda" 2>/dev/null | wc -l)"
  '

  echo
  echo "===== 4. 结果 json ====="
  docker exec "$CT" bash -lc 'ls -l /pgo/prof/run/pgo-train/*.json 2>/dev/null; ls -l /pgo/prof/run/pgo-train/ 2>/dev/null | head'

  echo
  echo "===== 5. 完成标志 ====="
  docker exec "$CT" bash -lc 'grep -E "全部完成|完成 bs8|ERROR|FATAL|错误" /pgo/prof/capture.log 2>/dev/null | tail -5'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
