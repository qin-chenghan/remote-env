#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 opt 冒烟失败原因：smoke 目录 logs/preflight.log 及文件清单；dry-run 看脚本行为。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
P=/home/qch/scripts/litehost_perf
D=$P/vllmBench-final/opt-smoke_20261225_091803

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：opt 冒烟失败原因（logs/preflight + dry-run）"
  echo

  echo "===== 1. 冒烟目录所有文件 ====="
  $DOLD exec $CT bash -lc "find $D -maxdepth 3 -ls 2>/dev/null | head -30"

  echo
  echo "===== 2. logs 下所有文件内容 ====="
  $DOLD exec $CT bash -lc "
    for f in $D/logs/*; do echo \"== \$f ==\"; head -40 \"\$f\"; done 2>/dev/null
  " 2>&1 | head -60

  echo
  echo "===== 3. dry-run（HOST_DRY_RUN=1，看 SERVER 行/错误） ====="
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    HOST_DRY_RUN=1 TEST_ID=dryrun_opt bash ./vllmBench_lite_opt.sh 2>&1 | tail -20
    echo rc=\$?
  " 2>&1 | tail -25

  echo
  echo "===== 4. 关键文件是否存在（容器内） ====="
  $DOLD exec $CT bash -lc "
    ls -la /home/qch/opt/corex311-cpython-vllm/bin/python3
    ls -la /home/qch/plugins/prefill_fuse/vllm_prefill_fuse/__init__.py /home/qch/plugins/qkkv/vllm_qkkv_fuse/__init__.py
    ls -la /home/qch/plugins/hugetext/hugetext_20261112/runtime/
    ls -la /home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6
    ls -la /home/hc/modules/Qwen3-32B-W8A8 | head -3
    /home/qch/opt/corex311-cpython-vllm/bin/python -c 'import vllm,torch;print(vllm.__version__,torch.__version__)' 2>&1 | tail -1
  " 2>&1 | tail -20

  echo
  echo "### 完成：opt 冒烟失败原因"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
