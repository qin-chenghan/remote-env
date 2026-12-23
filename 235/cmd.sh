#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。PGO 第 2 步：建 G1 采集 venv（复用 corex311 site-packages）→ 后台跑业务采集
#       （HOST_MEASURE=off，400 prompts，128/128，GCOV_PREFIX 落 gcda）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PGO=/home/qch/pgo
TV=/home/qch/opt/corex311-pgo-train
BASE=/home/z00992651/opt/corex311

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：PGO 第 2 步 G1 采集 venv + 启动业务采集"
  echo

  echo "===== 1. 建 G1 采集 venv ====="
  docker exec $CT bash -lc "
    set -e
    unset PYTHONPATH PYTHONHOME
    if [ ! -d $TV ]; then
      /home/qch/opt/cpython-vllm/G1/bin/python3.11 -m venv $TV
      cp -a $BASE/lib/python3.11/site-packages/. $TV/lib/python3.11/site-packages/
      echo venv-created
    else
      echo venv-exists
    fi
    $TV/bin/python -c 'import sys; print(sys.prefix, sys.version.split()[0])'
    $TV/bin/python -c 'import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)' 2>&1 | tail -1
  " 2>&1 | tail -6

  echo
  echo "===== 2. 清理旧 gcda / 采集目录 ====="
  docker exec $CT bash -lc "rm -rf $PGO/prof && mkdir -p $PGO/prof/gcda $PGO/prof/run"
  echo "1 128 128" > /tmp/x 2>/dev/null || true
  echo "128 128" > $PGO/cases_pgo.txt 2>/dev/null || true
  ls -la $PGO/cases_pgo.txt 2>/dev/null

  echo
  echo "===== 3. 后台启动业务采集（HOST_MEASURE=off, 400 prompts, 128/128） ====="
  docker exec -d $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source $BASE/bin/activate
    cd /home/qch/scripts/litehost_perf
    export HOST_MEASURE=off
    export PREFIX=$TV
    export PYTHON_BIN=$TV/bin/python3
    export TEST_ID=pgo-train
    export CASES_FILE=$PGO/cases_pgo.txt
    export NUM_PROMPTS=400
    export NUM_WARMUPS=16
    export CPU_RANGE=0-95,192-287
    export RESULT_ROOT=$PGO/prof/run
    export GCOV_PREFIX=$PGO/prof/gcda
    export GCOV_PREFIX_STRIP=0
    export PYTHONHASHSEED=0
    export UMD_MAXCOMMANDBUFFERSIZE=65536
    nohup bash ./vllmBench_lite_base.sh > $PGO/prof/run/pgo_train.log 2>&1 &
    echo started
  " 2>&1
  sleep 20
  echo "-- 进程 --"
  docker exec $CT bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -4"
  echo "-- 采集日志头 --"
  docker exec $CT bash -lc "head -10 $PGO/prof/run/pgo_train.log 2>/dev/null"

  echo
  echo "### 完成：G1 采集已启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
