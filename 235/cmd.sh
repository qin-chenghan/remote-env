#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。opt 9 case 已完成；取 base 的 host_summary FINAL 行与 base/opt 的 config，便于本地做对比。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

P=/home/qch/scripts/litehost_perf
B=$P/vllmBench/base_20261223_153304
O=$P/vllmBench/opt_20261223_175948

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：base/opt 9case 结果导出"
  echo

  echo "===== 1. base host_summary FINAL ====="
  grep -E '^FINAL' $B/host_summary/report.txt 2>/dev/null

  echo
  echo "===== 2. base summary.csv ====="
  cat $B/summary.csv 2>/dev/null

  echo
  echo "===== 3. opt host_summary FINAL ====="
  grep -E '^FINAL' $O/host_summary/report.txt 2>/dev/null

  echo
  echo "===== 4. base / opt config.txt（差异） ====="
  echo "-- base --"; cat $B/config.txt 2>/dev/null
  echo "-- opt --"; cat $O/config.txt 2>/dev/null

  echo
  echo "===== 5. opt 生效证据（server.log grep 计数） ====="
  for pat in 'PREFILL_FUSE plugin enabled' 'QKKV_FUSE plugin enabled' 'Compact token graph status=ready' 'Host opt modes='; do
    printf '%-40s %s\n' "$pat" "$(grep -c "$pat" $O/logs/server.log 2>/dev/null)"
  done
  echo "hugetext reports: $(ls $O/hugetext 2>/dev/null | wc -l)"
  echo "-- opt server.log 中 torch fastpath / mimalloc 迹象 --"
  grep -oE "torch_module_attr_fastpath[^ ]*|slot_native|libmimalloc[^ ]*" $O/logs/server.log 2>/dev/null | sort | uniq -c | head -5

  echo
  echo "### 完成：base/opt 9case 导出"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
