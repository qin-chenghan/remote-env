#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。导出 1225 base/opt 9case 结果（summary、FINAL、config）与 1215 base 对照；opt 生效证据。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
P=/home/qch/scripts/litehost_perf
R=$P/vllmBench-final
B=$R/1225-base_20261225_092711
O=$R/1225-opt_20261225_092711
B0=$R/1215-final-base_20261215_115249

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：导出 1225 base/opt 9case"
  echo

  echo "===== 1. 1225-base summary.csv ====="
  cat $B/summary.csv 2>/dev/null
  echo
  echo "===== 2. 1225-opt summary.csv ====="
  cat $O/summary.csv 2>/dev/null

  echo
  echo "===== 3. 1225-base FINAL ====="
  grep -E '^FINAL' $B/host_summary/report.txt 2>/dev/null
  echo "===== 4. 1225-opt FINAL ====="
  grep -E '^FINAL' $O/host_summary/report.txt 2>/dev/null
  echo "===== 5. 1215-base FINAL ====="
  grep -E '^FINAL' $B0/host_summary/report.txt 2>/dev/null
  echo "===== 6. 1215-base summary.csv ====="
  cat $B0/summary.csv 2>/dev/null

  echo
  echo "===== 7. config 对照 ====="
  echo "-- base --"; cat $B/config.txt 2>/dev/null
  echo "-- opt --"; cat $O/config.txt 2>/dev/null

  echo
  echo "===== 8. opt 生效证据（opt 9case server.log） ====="
  for pat in 'PREFILL_FUSE plugin enabled' 'QKKV_FUSE plugin enabled' 'Compact token graph status=ready' 'Host opt modes='; do
    printf '%-40s %s\n' "$pat" "$(grep -c "$pat" $O/logs/server.log 2>/dev/null)"
  done
  echo "hugetext reports: $(ls $O/hugetext 2>/dev/null | wc -l)"

  echo
  echo "### 完成：1225 base/opt 导出"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
