#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。定位基线数据是哪个脚本/哪次命令跑出来的（结果目录日志、config、脚本 diff、历史命令）。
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
  echo "### 只读：定位基线数据的来源脚本"
  echo

  echo "===== 1. 结果目录文件清单（取 2 份完整 9case + 最新 1 份） ====="
  for d in litehost_case_20261221_142047 litehost_case_20261222_165052 litehost_case_20261223_113645; do
    echo "== $d =="
    find "$Z/vllmBench/$d" -maxdepth 2 -type f -printf '%TY-%Tm-%Td %TH:%TM  %8s  %p\n' 2>/dev/null | sort | head -30
  done

  echo
  echo "===== 2. 结果目录里的 config / session / server 命令行 ====="
  for d in litehost_case_20261221_142047 litehost_case_20261222_165052 litehost_case_20261223_113645; do
    echo "== $d =="
    for f in config.txt session.json server.pid; do
      [ -f "$Z/vllmBench/$d/$f" ] && { echo "-- $f --"; head -40 "$Z/vllmBench/$d/$f"; }
    done
    echo "-- logs/ 清单 --"
    ls -la "$Z/vllmBench/$d/logs" 2>/dev/null | head -15
    echo "-- logs/server.log 头部 40 行 --"
    head -40 "$Z/vllmBench/$d/logs/server.log" 2>/dev/null
    echo "-- logs/server.log 中的 taskset / vllm / python 命令行 --"
    grep -nE "taskset|python|vllm|CPU_RANGE|PREFIX|HOST_MEASURE|LD_PRELOAD" "$Z/vllmBench/$d/logs/server.log" 2>/dev/null | head -20
    echo "-- 任一 bench_*.log 头部 15 行 --"
    bf=$(ls "$Z/vllmBench/$d/logs"/bench_*.log 2>/dev/null | head -1)
    [ -n "$bf" ] && { echo "file=$bf"; head -15 "$bf"; }
  done

  echo
  echo "===== 3. 脚本候选与哈希/权限/mtime ====="
  ls -la $Z/litehost_perf/vllmBench_lite.sh $Z/litehost_perf/vllmBench_lite.sh.bak $Z/litehost_perf/vllmBench_lite.sh.instrumented $Z/Huawei_ts_program/test/test_metrics/vllmBench.sh $Z/start_corex.sh $Z/litehost_perf/run_next.sh $Z/litehost_perf/run_ladder.sh $Z/litehost_perf/run_diagnostic.sh 2>/dev/null
  sha256sum $Z/litehost_perf/vllmBench_lite.sh $Z/litehost_perf/vllmBench_lite.sh.bak $Z/litehost_perf/vllmBench_lite.sh.instrumented $Z/Huawei_ts_program/test/test_metrics/vllmBench.sh 2>/dev/null

  echo
  echo "===== 4. 脚本差异摘要（vllmBench_lite.sh vs .bak vs .instrumented） ====="
  echo "-- diff .bak vs current（前 60 行）--"
  diff $Z/litehost_perf/vllmBench_lite.sh.bak $Z/litehost_perf/vllmBench_lite.sh 2>/dev/null | head -60
  echo "-- diff current vs .instrumented（前 60 行）--"
  diff $Z/litehost_perf/vllmBench_lite.sh $Z/litehost_perf/vllmBench_lite.sh.instrumented 2>/dev/null | head -60
  echo "-- Huawei_ts_program/test/test_metrics/vllmBench.sh 头部 40 行 --"
  head -40 $Z/Huawei_ts_program/test/test_metrics/vllmBench.sh 2>/dev/null

  echo
  echo "===== 5. 结果目录里的 host_summary / litehost 内容 ====="
  d=litehost_case_20261222_165052
  ls -la "$Z/vllmBench/$d/host_summary" "$Z/vllmBench/$d/litehost" 2>/dev/null | head -20
  head -20 "$Z/vllmBench/$d/host_summary/report.txt" 2>/dev/null
  find "$Z/vllmBench/$d/litehost" -maxdepth 2 -type f 2>/dev/null | head -10

  echo
  echo "===== 6. 历史命令（root / z00992651）中与 vllmBench/start_corex 相关 ====="
  for f in /root/.bash_history $Z/.bash_history; do
    [ -r "$f" ] && { echo "-- $f --"; grep -nE "vllmBench|start_corex|CPU_RANGE|CASES_FILE|litehost_perf|corex311|HOST_MEASURE|TEST_ID" "$f" 2>/dev/null | tail -40; }
  done
  echo "-- 所有用户 .bash_history --"
  ls -la /home/*/.bash_history 2>/dev/null
  echo "-- /root/.bash_history 末尾 40 行 --"
  tail -40 /root/.bash_history 2>/dev/null

  echo
  echo "===== 7. 文件时间线（脚本 mtime vs 结果目录 mtime） ====="
  stat -c '%y  %n' $Z/litehost_perf/vllmBench_lite.sh $Z/litehost_perf/vllmBench_lite.sh.bak $Z/litehost_perf/vllmBench_lite.sh.instrumented $Z/start_corex.sh $Z/lite_cases.txt $Z/litehost_perf/lhctl.py 2>/dev/null
  stat -c '%y  %n' $Z/vllmBench/litehost_case_* 2>/dev/null | sort

  echo
  echo "### 完成：定位基线数据来源"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
