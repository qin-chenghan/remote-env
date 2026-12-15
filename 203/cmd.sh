#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

B=/home/qch/scripts/litehost_perf/vllmBench_lite_base.sh

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：读 203 现有 base 脚本的关键配置，确认 python/绑核/case 口径。"

  echo
  echo "== 1. 关键变量 =="
  grep -nE '^(MODEL_PATH|TEST_ID|PREFIX|PYTHON_BIN|GPU_LIST|GPUS_PER_INSTANCE|PORT|NUM_PROMPTS|NUM_WARMUPS|MAX_CONCURRENCY|CASE_INTERVAL|CPU_RANGE|HOST_MEASURE|HOST_PATH|MIMALLOC|HOST_TOOLKIT|BASE_DIR|RUN_DIR)=' "$B"

  echo
  echo "== 2. CASES =="
  sed -n '/^CASES=(/,/^)/p' "$B"

  echo
  echo "== 3. 服务端优化开关与 PYTHONPATH 注入 =="
  sed -n '/^SERVER_EXTRA_ENV=(/,/^)/p' "$B"
  grep -n 'PYTHONPATH\|LD_PRELOAD\|MIMALLOC\|HUGE' "$B" | head -20

  echo
  echo "== 4. 脚本头部注释（了解来源与口径）=="
  head -25 "$B"

  echo
  echo "== 5. python 实际位置 =="
  P=$(grep -m1 -oP '^PYTHON_BIN=\"\$\{PYTHON_BIN:-\K[^}]+' "$B"); echo "脚本内 PYTHON_BIN 解析: $P"
  for c in /opt/corex311/bin/python3 /opt/corex311-cpython-vllm/bin/python3 /usr/bin/python3; do
    [ -x "$c" ] && echo "存在: $c -> $($c -V 2>&1)"
  done
  echo "-- /opt 下的 corex 目录 --"
  ls -d /opt/*corex* /opt/*vllm* 2>/dev/null | head

  echo
  echo "== 6. 上一轮 base 数据的配置快照 =="
  ls -dt /home/qch/scripts/litehost_perf/vllmBench/*/ 2>/dev/null | head -3
  LAST=$(ls -dt /home/qch/scripts/litehost_perf/vllmBench/*/ 2>/dev/null | head -1)
  if [ -n "$LAST" ]; then echo "-- $LAST --"; cat "$LAST/config.txt" 2>/dev/null | head -30; fi
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
