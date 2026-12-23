#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。更新 opt 脚本 verify_opt_hooks（加 compact_greedy / host_opt 检查）→ 单 case 128/128 冒烟。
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
  echo "### 写入：opt 脚本 verify 更新 + 单 case 冒烟"
  echo

  echo "===== 1. 更新 opt 脚本 ====="
  cp -f "$DIR/payload/vllmBench_lite_opt_235.sh" "$P/vllmBench_lite_opt.sh"
  chmod +x "$P/vllmBench_lite_opt.sh"
  grep -n "Compact token graph\|Host opt modes" "$P/vllmBench_lite_opt.sh"
  bash -n "$P/vllmBench_lite_opt.sh" && echo "syntax OK"

  echo
  echo "===== 2. 预检（GPU / 端口） ====="
  ixsmi 2>/dev/null | grep -E "MiB /" | head -6
  docker exec $CT bash -lc "ss -lnt 2>/dev/null | grep 8848 || echo '8848 free'"

  echo
  echo "===== 3. 单 case 冒烟（128 128） ====="
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export TEST_ID=opt-smoke_$(date +%Y%m%d_%H%M%S)
    echo '128 128' > /home/qch/scripts/litehost_perf/cases_smoke_opt.txt
    export CASES_FILE=/home/qch/scripts/litehost_perf/cases_smoke_opt.txt
    export CASE_INTERVAL=10
    bash ./vllmBench_lite_opt.sh
  " 2>&1 | tail -50
  echo "smoke_rc=$?"

  echo
  echo "===== 4. 冒烟结果与生效证据 ====="
  d=$(ls -dt $P/vllmBench/opt-smoke_* 2>/dev/null | head -1)
  echo "dir=$d"
  [ -n "$d" ] && cat "$d/summary.csv" 2>/dev/null
  [ -n "$d" ] && grep -cE 'PREFILL_FUSE plugin enabled|QKKV_FUSE plugin enabled|Compact token graph status=ready|Host opt modes=' "$d/logs/server.log" 2>/dev/null
  [ -n "$d" ] && grep -E 'PREFILL_FUSE plugin enabled|QKKV_FUSE plugin enabled|Compact token graph status=ready|Host opt modes=' "$d/logs/server.log" 2>/dev/null | head -12
  [ -n "$d" ] && ls "$d/hugetext" 2>/dev/null | wc -l

  echo
  echo "### 完成：opt 单 case 冒烟"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
