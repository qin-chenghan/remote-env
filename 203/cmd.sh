#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。203 PGO 第 2 步：建 G1 采集 venv（复用 /opt/corex311 site-packages）
#       → 后台跑业务采集（HOST_MEASURE=off，400 prompts，128/128，GCOV_PREFIX 落 gcda）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
PGO=/home/qch/pgo
TV=/home/qch/opt/corex311-pgo-train

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：203 PGO 第 2 步 G1 采集 venv + 业务采集"
  echo

  echo "===== 1. 查看 base 脚本可覆盖的变量 ====="
  grep -nE "^(MODEL_PATH|PREFIX|PYTHON_BIN|CPU_RANGE|TEST_ID|CASES_FILE|RESULT_ROOT|HOST_MEASURE|NUM_PROMPTS)=" /home/qch/scripts/litehost_perf/vllmBench_lite_final_base.sh 2>/dev/null | head -20
  ls -la /home/qch/scripts/litehost_perf/vllmBench_lite_final_base.sh

  echo
  echo "===== 2. 建 G1 采集 venv ====="
  $DOLD exec $CT bash -lc "
    set -e
    unset PYTHONPATH PYTHONHOME
    if [ ! -d $TV ]; then
      /home/qch/opt/cpython-vllm/G1/bin/python3.11 -m venv $TV
      cp -a /opt/corex311/lib/python3.11/site-packages/. $TV/lib/python3.11/site-packages/
      echo venv-created
    else
      echo venv-exists
    fi
    $TV/bin/python -c 'import sys; print(sys.prefix, sys.version.split()[0])'
    $TV/bin/python -c 'import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)' 2>&1 | tail -1
  " 2>&1 | tail -6

  echo
  echo "===== 3. 清理旧 gcda / 采集目录 ====="
  $DOLD exec $CT bash -lc "rm -rf $PGO/prof && mkdir -p $PGO/prof/gcda $PGO/prof/run"
  echo '128 128' > $PGO/cases_pgo.txt
  echo '128 128' > /home/qch/cases_pgo.txt
  cat /home/qch/cases_pgo.txt

  echo
  echo "===== 4. 后台启动业务采集（HOST_MEASURE=off, 400 prompts, 128/128） ====="
  $DOLD exec -d $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export HOST_MEASURE=off
    export PREFIX=$TV
    export PYTHON_BIN=$TV/bin/python3
    export TEST_ID=pgo-train
    export CASES_FILE=/home/qch/cases_pgo.txt
    export NUM_PROMPTS=400
    export NUM_WARMUPS=16
    export CPU_RANGE=0-15,128-143
    export RESULT_ROOT=$PGO/prof/run
    export GCOV_PREFIX=$PGO/prof/gcda
    export GCOV_PREFIX_STRIP=0
    export PYTHONHASHSEED=0
    export UMD_MAXCOMMANDBUFFERSIZE=65536
    nohup bash ./vllmBench_lite_final_base.sh > $PGO/prof/pgo_train.log 2>&1 &
    echo started
  " 2>&1
  sleep 20
  echo "-- 进程 --"
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'vllmBench_lite|api_server' | grep -v grep | head -4"
  echo "-- 采集日志头 --"
  $DOLD exec $CT bash -lc "head -10 $PGO/prof/pgo_train.log 2>/dev/null"

  echo
  echo "### 完成：203 G1 采集已启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
