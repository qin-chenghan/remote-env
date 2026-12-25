#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。导出 1225 base/opt 9case 的 host_summary rank 行（用于算 T/S 均值）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
R=/home/qch/scripts/litehost_perf/vllmBench-final

{
  echo "### server: 203"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：导出 1225 base/opt host_summary rank 行"
  echo
  for t in 1225-base_20261225_092711 1225-opt_20261225_092711; do
    echo "########## $t ##########"
    $DOLD exec $CT bash -lc "awk '/^CASE:/{c=\$2} /rank[0-9]+ pid=/{print c, \$0}' $R/$t/host_summary/report.txt" 2>/dev/null
  done
  echo "### 完成"
} 2>&1 | tee "$OUT"
