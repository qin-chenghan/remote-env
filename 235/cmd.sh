#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。导出 235 TP2 base/opt 报告的 graph/no_graph 拆分（对齐 32 已有数据）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf/vllmBench-tp2
B=$P/tp2-base_20261225_162654
O=$P/tp2-opt_20261225_162654

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 TP2 报告 graph/no_graph 拆分"
  echo

  echo "===== 1. base report: all/graph/no_graph ====="
  docker exec "$CT" bash -lc "grep -E '^CASE:|all_formal|graph_formal|no_graph_formal|^FINAL' $B/host_summary/report.txt" 2>&1
  echo

  echo "===== 2. opt report: all/graph/no_graph ====="
  docker exec "$CT" bash -lc "grep -E '^CASE:|all_formal|graph_formal|no_graph_formal|^FINAL' $O/host_summary/report.txt" 2>&1
  echo

  echo "===== 3. 配置确认（cudagraph / compact / 采样小图） ====="
  docker exec "$CT" bash -lc "grep -E 'compilation_config|gpus=' $B/config.txt $O/config.txt" 2>&1
  echo

  echo "=== 完成：235 TP2 graph/no_graph ==="
} 2>&1 | tee "$OUT"
