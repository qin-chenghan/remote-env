#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。改名 G1 采集 venv -> /opt/corex311-pgo-train；清旧 gcda；后台启动采集(1 case 128/128, 400 prompts)。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：venv 改名 + 清 gcda + 启动 G1 profile 采集"

  echo
  echo "===== 1. 改名 /opt/corex311-g1 -> /opt/corex311-pgo-train（临时采集 venv）====="
  docker exec "$CT" bash -lc '
    set -e
    [ -d /opt/corex311-g1 ] && mv /opt/corex311-g1 /opt/corex311-pgo-train
    env -u PYTHONPATH -u PYTHONHOME /opt/corex311-pgo-train/bin/python -c "import sys; print(\"prefix:\", sys.prefix, sys.version.split()[0])"
    env -u PYTHONPATH -u PYTHONHOME /opt/corex311-pgo-train/bin/python -c "import vllm; print(\"vllm\", vllm.__version__)" 2>&1 | tail -1
  ' 2>&1 | tail -5

  echo
  echo "===== 2. 清旧 gcda / probe，准备采集目录 ====="
  docker exec "$CT" bash -lc '
    rm -rf /pgo/gcda_probe /pgo/prof
    mkdir -p /pgo/prof
    printf "128 128\n" > /pgo/prof/cases.txt
    find /pgo/g1/obj -name "*.gcda" -delete
    echo "gcno: $(find /pgo/g1/obj -name "*.gcno" | wc -l)  gcda(now): $(find /pgo/g1/obj -name "*.gcda" | wc -l)"
    ls /pgo/g1/obj/Python/ceval.* 2>/dev/null | head -3
    ls /pgo/g1/obj | head -8
  ' 2>&1 | head -15

  echo
  echo "===== 3. 后台启动采集：G1 venv + 400 prompts/128,128 + UMD=65536 + GCOV_PREFIX ====="
  docker exec -d "$CT" bash -lc "
    cd $D
    export HOST_MEASURE=off PREFIX=/opt/corex311-pgo-train PYTHON_BIN=/opt/corex311-pgo-train/bin/python3 \
      HOST_TOOLKIT=$D MODEL_PATH=/home/models/Qwen3-32B-W8A8 CPU_RANGE=64-127 \
      NUM_PROMPTS=400 NUM_WARMUPS=16 CASES_FILE=/pgo/prof/cases.txt \
      RESULT_ROOT=/pgo/prof/run TEST_ID=pgo-train \
      GCOV_PREFIX=/pgo/prof/gcda GCOV_PREFIX_STRIP=0 PYTHONHASHSEED=0 UMD_MAXCOMMANDBUFFERSIZE=65536
    bash $D/vllmBench_lite_base.sh > /pgo/prof/capture.log 2>&1
  "
  sleep 15
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -4"
  echo "-- 日志头 --"
  docker exec "$CT" bash -lc 'tail -12 /pgo/prof/capture.log 2>/dev/null'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
