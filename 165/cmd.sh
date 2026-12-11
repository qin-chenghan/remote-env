#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。统计昇腾主线程里 Python 相关采样的总占比，
#   与天数对比，判断"上游负载"（Python/调度部分）是否一致。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
R=/home/qch/perf165_main
{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 昇腾 Python 采样占比（只读）"
  echo
  echo "== libpython 采样合计 =="
  perf report -i $R/lh.data --stdio -g none --no-children 2>/dev/null | grep "libpython" | awk '{gsub(/%/,"",$1); s+=$1} END{printf "  合计 %.2f%%\n", s}'
  echo "-- 明细前 15 --"
  perf report -i $R/lh.data --stdio -g none --no-children 2>/dev/null | grep "libpython" | head -15
  echo
  echo "== 其它主要类别 =="
  perf report -i $R/lh.data --stdio -g none --no-children 2>/dev/null | grep -vE "^#|^$" | head -30
  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo; echo "### exit: $rc"; echo "### log: $OUT"; exit "$rc"
