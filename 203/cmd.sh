#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "### 本轮只读：取 1205 海光 base（opt203_base）的 litehost 汇总与配置。"
  echo "### 不启服务、不写 run 目录、不跑 GPU、不装包。"

  BASE=/home/qch/opt203/runs/base

  echo
  echo "== 1. 目录结构 =="
  ls -la "$BASE" 2>&1 || true

  echo
  echo "== 2. config.txt =="
  cat "$BASE/config.txt" 2>&1 || echo "(无 config.txt)"

  echo
  echo "== 3. summary.csv 完整性 =="
  cat "$BASE/summary.csv" 2>&1 || echo "(无 summary.csv)"
  echo "-- 非 100 成功的 case --"
  awk -F, 'NR>1 && $3!=100{print $2,$3}' "$BASE/summary.csv" 2>/dev/null || true
  echo "case 行数: $(awk -F, 'NR>1' "$BASE/summary.csv" 2>/dev/null | wc -l)"

  echo
  echo "== 4. litehost 明细 =="
  ls "$BASE/litehost" 2>&1 || true

  echo
  echo "== 5. host_summary/report.txt =="
  cat "$BASE/host_summary/report.txt" 2>&1 || echo "(无 host_summary/report.txt)"

  echo
  echo "== 6. server.log 中的测量/优化标记 =="
  grep -Eo '\[COREX_HOST_OPT\][^"]{0,120}|Host opt modes=[^"]{0,120}|PREFILL_FUSE plugin enabled|QKKV_FUSE plugin enabled' \
      "$BASE/logs/server.log" 2>/dev/null | head -10 || echo "(无匹配)"
  echo "-- server.log 尾部 --"
  tail -5 "$BASE/logs/server.log" 2>/dev/null || true

  echo
  echo "### 完成：只读检查 1205 海光 base"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
