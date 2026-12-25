#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。导出 235 base/opt 9case 的 host_summary rank 行（补齐 T/S 真实值）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

P=/home/qch/scripts/litehost_perf/vllmBench
B=$P/base_20261223_153304
O=$P/opt_20261223_175948

{
  echo "### server: 235"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：导出 235 base/opt host_summary rank 行（T/S）"
  echo
  for d in "$B" "$O"; do
    echo "########## $(basename $d) ##########"
    awk '/^CASE:/{c=$2} /rank[0-9]+ pid=/{print c, $0}' "$d/host_summary/report.txt" 2>/dev/null
  done
  echo "### 完成"
} 2>&1 | tee "$OUT"
