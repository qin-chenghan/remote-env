#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。定位 opt 冒烟 rc=1：手动跑 lhctl init 看报错；bash -x 跑 smoke 看最后几步。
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
  echo "### 只读：定位 opt 冒烟 rc=1"
  echo

  echo "===== 1. 手动跑 lhctl.py init ====="
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    source /opt/corex311/bin/activate
    cd $P
    mkdir -p /tmp/lh_probe_$$ && rm -rf /tmp/lh_probe_$$ && mkdir -p /tmp/lh_probe_$$
    $P/vllmBench_lite_opt.sh 2>/dev/null >/dev/null || true
  " 2>&1 | tail -5

  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    source /opt/corex311/bin/activate
    PY=/home/qch/opt/corex311-cpython-vllm/bin/python3
    ls -la /tmp/lh_probe_test 2>/dev/null
    mkdir -p /tmp/lh_probe_test
    \$PY $P/lhctl.py init --run-dir /tmp/lh_probe_test --timeout 120 --max-scopes 200000; echo init_rc=\$?
  " 2>&1 | tail -10

  echo
  echo "===== 2. bash -x 跑 opt 冒烟（单 case），取最后 40 行 ====="
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    source /opt/corex311/bin/activate
    cd $P
    echo '128 128' > $P/cases_smoke_opt.txt
    export CASES_FILE=$P/cases_smoke_opt.txt
    export CASE_INTERVAL=10
    export TEST_ID=dbg-smoke_$(date +%Y%m%d_%H%M%S)
    bash -x ./vllmBench_lite_opt.sh > /tmp/dbg_smoke.log 2>&1
    echo rc=\$?
    tail -40 /tmp/dbg_smoke.log
  " 2>&1 | tail -50

  echo
  echo "### 完成：定位 opt 冒烟 rc=1"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
