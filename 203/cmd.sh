#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。部署 203 opt 脚本 + 单 case 128/128 冒烟（前台，最多 900s）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
P=/home/qch/scripts/litehost_perf
SRC="$DIR/payload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：203 opt 脚本部署 + 单 case 冒烟"
  echo

  echo "===== 1. 部署 opt 脚本 ====="
  cp -f "$SRC/vllmBench_lite_opt_203.sh" "$P/vllmBench_lite_opt.sh"
  chmod +x "$P/vllmBench_lite_opt.sh"
  bash -n "$P/vllmBench_lite_opt.sh" && echo "syntax OK"
  grep -n '^PREFIX=\|^HOST_PATH=\|^MIMALLOC=\|^HUGE_ROOT=\|^PLUGIN_PATH=\|^TORCH_MODULE_ATTR_FASTPATH=' "$P/vllmBench_lite_opt.sh" | head -8
  echo "-- 组件存在性 --"
  ls -la /home/qch/opt/corex311-cpython-vllm/bin/python3 /home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6 /home/qch/plugins/hugetext/hugetext_20261112/runtime/_hugetext*.so 2>&1 | head -5

  echo
  echo "===== 2. 预检 ====="
  ixsmi 2>/dev/null | grep -E "MiB /" | head -4
  $DOLD exec $CT bash -lc "ss -lnt 2>/dev/null | grep 8848 || echo '8848 free'"

  echo
  echo "===== 3. 单 case 冒烟（128 128，前台，最多 900s） ====="
  echo '128 128' > "$P/cases_smoke_opt.txt"
  timeout 900 $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export TEST_ID=opt-smoke_$(date +%Y%m%d_%H%M%S)
    export CASES_FILE=/home/qch/scripts/litehost_perf/cases_smoke_opt.txt
    export CASE_INTERVAL=10
    bash ./vllmBench_lite_opt.sh
  " 2>&1 | tail -50
  echo "smoke_rc=${PIPESTATUS[0]}"

  echo
  echo "===== 4. 冒烟结果与生效证据 ====="
  d=$(ls -dt $P/vllmBench/opt-smoke_* 2>/dev/null | head -1)
  echo "dir=$d"
  [ -n "$d" ] && cat "$d/summary.csv" 2>/dev/null
  [ -n "$d" ] && grep -E 'PREFILL_FUSE plugin enabled|QKKV_FUSE plugin enabled|Compact token graph status=ready|Host opt modes=' "$d/logs/server.log" 2>/dev/null | head -10
  [ -n "$d" ] && echo "hugetext reports: $(ls "$d/hugetext" 2>/dev/null | wc -l)"

  echo
  echo "### 完成：203 opt 单 case 冒烟"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
