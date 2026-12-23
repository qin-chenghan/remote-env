#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。opt 单 case 冒烟已通过；后台启动 opt 9 case 正式采集。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：启动 opt 9 case 正式采集"
  echo

  echo "===== 1. 清理冒烟目录 ====="
  rm -rf $P/vllmBench/opt-smoke_*
  ls -la $P/vllmBench/ 2>/dev/null

  echo
  echo "===== 2. 预检 ====="
  ixsmi 2>/dev/null | grep -E "MiB /" | head -6
  docker exec $CT bash -lc "ss -lnt 2>/dev/null | grep 8848 || echo '8848 free'"

  echo
  echo "===== 3. 后台启动 opt 9 case ====="
  TEST_ID="opt_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TEST_ID"
  docker exec -d $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export TEST_ID=$TEST_ID
    unset CASES_FILE
    nohup bash ./vllmBench_lite_opt.sh > /home/qch/scripts/litehost_perf/opt_run.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'vllmBench_lite_opt|api_server' | grep -v grep | head -4"
  echo "-- opt_run.log 头 --"
  docker exec $CT bash -lc "head -12 /home/qch/scripts/litehost_perf/opt_run.log 2>/dev/null"

  echo
  echo "### 完成：opt 9 case 已后台启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
