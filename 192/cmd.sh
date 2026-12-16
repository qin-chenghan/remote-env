#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。清 vllmBench 旧数据（zip自带的 litehost_gap_* + 冒烟 smoke-base_*）→ 后台启动 base 9 case 采集。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
CT=corex5-py311
V=$D/vllmBench
BASE_LOG=/home/qch/scripts/litehost_perf/base_run.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：清理 vllmBench 旧数据 + 后台启动 base 9 case"

  echo
  echo "===== 1. 清理前确认 ====="
  ls -1 "$V" 2>/dev/null | head -30
  echo "-- 计数 --"; ls -1 "$V" 2>/dev/null | wc -l
  echo "-- 残留进程（应为空）--"; pgrep -af 'vllmBench_lite_base|api_server' || echo "无"

  echo
  echo "===== 2. 清理：删 vllmBench 下所有旧目录（zip 自带 + 冒烟） ====="
  rm -rf "$V"/litehost_gap_* 2>/dev/null
  rm -rf "$V"/smoke-base_* 2>/dev/null
  [ -d "$V" ] && find "$V" -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} + 2>/dev/null
  echo "清理后："
  ls -la "$V" 2>/dev/null | head

  echo
  echo "===== 3. 后台启动 base 9 case 采集 ====="
  TID="1216-base_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TID"
  : > "$BASE_LOG"
  docker exec -d "$CT" bash -lc "cd $D && TEST_ID=$TID bash ./vllmBench_lite_base.sh > $BASE_LOG 2>&1"
  sleep 8
  echo "-- 容器内进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -6"
  echo "-- 日志头 --"
  tail -20 "$BASE_LOG" 2>/dev/null

  echo
  echo "===== 4. 查询方式 ====="
  echo "进度: tail -f $BASE_LOG"
  echo "结果: $D/vllmBench/$TID/"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
