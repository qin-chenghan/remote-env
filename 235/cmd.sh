#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。导出 235 TP2 base/opt 9case 完整结果（summary.csv + FINAL + rank 行 + config）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
B=$P/vllmBench-tp2/tp2-base_20261225_162654
O=$P/vllmBench-tp2/tp2-opt_20261225_162654

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：导出 235 TP2 base/opt 9case 数据"
  echo

  echo "===== 1. config（base / opt）====="
  docker exec "$CT" bash -lc "echo '-- base --'; cat $B/config.txt; echo '-- opt --'; cat $O/config.txt" 2>&1

  echo
  echo "===== 2. base summary.csv ====="
  docker exec "$CT" bash -lc "cat $B/summary.csv" 2>&1

  echo
  echo "===== 3. opt summary.csv ====="
  docker exec "$CT" bash -lc "cat $O/summary.csv" 2>&1

  echo
  echo "===== 4. base FINAL / host_summary ====="
  docker exec "$CT" bash -lc "grep -E '^FINAL' $B/host_summary/report.txt" 2>&1

  echo
  echo "===== 5. opt FINAL / host_summary ====="
  docker exec "$CT" bash -lc "grep -E '^FINAL' $O/host_summary/report.txt" 2>&1

  echo
  echo "===== 6. 逐 case rank 行（T/S/H/G）base ====="
  docker exec "$CT" bash -lc "awk '/^CASE:/{c=\$2} /rank[0-9]+ pid=/{print c, \$0}' $B/host_summary/report.txt" 2>&1

  echo
  echo "===== 7. 逐 case rank 行（T/S/H/G）opt ====="
  docker exec "$CT" bash -lc "awk '/^CASE:/{c=\$2} /rank[0-9]+ pid=/{print c, \$0}' $O/host_summary/report.txt" 2>&1

  echo
  echo "===== 8. opt 生效证据 ====="
  docker exec "$CT" bash -lc "
    s=$O/logs/server.log
    for pat in 'PREFILL_FUSE plugin enabled' 'QKKV_FUSE plugin enabled' 'Compact token graph status=ready' 'Host opt modes='; do
      printf '%-40s %s\n' \"\$pat\" \"\$(grep -c \"\$pat\" \$s 2>/dev/null)\"
    done
    echo \"hugetext reports: \$(ls $O/hugetext 2>/dev/null | wc -l)\"
    echo '-- errors --'; grep -E 'ERROR|Traceback' $B/logs/server.log $O/logs/server.log 2>/dev/null | tail -5
  " 2>&1
  echo
  echo "### 完成：235 TP2 数据导出"
} 2>&1 | tee "$OUT"
