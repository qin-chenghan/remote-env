#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。定位 opt 冒烟 rc=1（冒烟失败但 server.log 未生成）：手动 lhctl init + bash -x 单 case。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：bash -x 定位 opt 冒烟 rc=1"
  echo

  echo "===== 1. 手动 lhctl init 到空目录 ====="
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    PY=/home/qch/opt/corex311-cpython-vllm/bin/python3
    rm -rf /tmp/lh_probe_test && mkdir -p /tmp/lh_probe_test
    \$PY $P/lhctl.py init --run-dir /tmp/lh_probe_test --timeout 120 --max-scopes 200000
    echo init_rc=\$?
  " 2>&1 | tail -8

  echo
  echo "===== 2. bash -x 跑 opt 冒烟（单 case 128/128，最多 300s） ====="
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    source /opt/corex311/bin/activate
    cd $P
    echo '128 128' > $P/cases_smoke_opt.txt
    export CASES_FILE=$P/cases_smoke_opt.txt
    export CASE_INTERVAL=10
    export TEST_ID=dbg-smoke_\$(date +%Y%m%d_%H%M%S)
    timeout 300 bash -x ./vllmBench_lite_opt.sh > /tmp/dbg_smoke.log 2>&1
    echo rc=\$?
    echo '-- tail 50 --'
    tail -50 /tmp/dbg_smoke.log
  " 2>&1 | tail -70

  echo
  echo "### 完成：bash -x 定位"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
