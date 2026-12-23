#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。检查 /home/z00992651 的 vllmBench / litehost_perf 残留、脚本、已有结果、插件。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
Z=/home/z00992651

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：/home/z00992651 残留检查"
  echo

  echo "===== 1. 顶层结构 ====="
  ls -la $Z 2>/dev/null | head -40
  echo "-- 目录树（2 层）--"
  find $Z -maxdepth 2 -type d 2>/dev/null | head -60

  echo
  echo "===== 2. vllmBench 脚本 ====="
  find $Z -maxdepth 3 -name "*.sh" 2>/dev/null | head -30
  echo "-- vllmBench 目录 --"
  ls -la $Z/vllmBench 2>/dev/null | head -40
  echo "-- litehost_perf 目录 --"
  ls -la $Z/litehost_perf 2>/dev/null | head -40

  echo
  echo "===== 3. 已有结果 ====="
  echo "-- 结果目录（时间/大小）--"
  ls -lt $Z/vllmBench 2>/dev/null | head -25
  echo "-- 每个 summary.csv 行数 --"
  for f in $Z/vllmBench/*/summary.csv; do
    [ -f "$f" ] && echo "$(basename $(dirname $f)): $(wc -l < $f) lines"
  done 2>/dev/null | head -25
  echo "-- 最近一份 summary.csv 全文 --"
  latest=$(ls -t $Z/vllmBench/*/summary.csv 2>/dev/null | head -1)
  echo "latest=$latest"
  [ -n "$latest" ] && cat "$latest"
  echo "-- 最近一份目录内容 --"
  [ -n "$latest" ] && ls -la "$(dirname $latest)" | head -20

  echo
  echo "===== 4. 插件（opt 需要：mimalloc/hugetext/prefill_fuse/qkkv） ====="
  ls -la $Z/plugins 2>/dev/null | head -20
  find $Z /home -maxdepth 4 -type d \( -name "mimalloc" -o -name "hugetext" -o -name "prefill_fuse" -o -name "qkkv" -o -name "plugins" \) 2>/dev/null | head -20
  echo "-- venv --"
  ls -d $Z/*venv* $Z/.venv* /opt/*venv* 2>/dev/null | head -10
  echo "-- 已有 vllmBench 脚本开头（看配置）--"
  f=$(find $Z -maxdepth 3 -name "vllmBench*.sh" 2>/dev/null | head -1)
  echo "script=$f"
  [ -n "$f" ] && head -80 "$f"

  echo
  echo "===== 5. start_corex.sh / watcher ====="
  ls -la $Z/start_corex.sh $Z/watcher_*.log 2>/dev/null | head -10
  head -60 $Z/start_corex.sh 2>/dev/null

  echo
  echo "===== 6. 其他可能相关目录 ====="
  ls -la $Z/Huawei_ts_program 2>/dev/null | head -20
  ls -la $Z/Huawei_ts_program/test/test_metrics 2>/dev/null | head -20

  echo
  echo "### 完成：/home/z00992651 残留检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
