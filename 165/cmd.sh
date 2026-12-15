#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。两件事：
#   1) 确认 CPU 频率上限（2.6 是否硬上限）；
#   2) 统计上次 perf 数据里 Python 采样占比，判断上游负载是否与天数一致。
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
  echo "### script: 频率上限 + Python 采样占比（只读）"

  echo
  echo "== 1. CPU 频率上限 =="
  echo "-- 型号与当前频率 --"
  lscpu | grep -E "型号名称|CPU 最大 MHz|CPU 最小 MHz|每个核的线程数|每个座的核数|座："
  echo "-- cpufreq 上限 --"
  for f in /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq \
           /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq \
           /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_frequencies \
           /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor \
           /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq; do
    [ -f "$f" ] && printf "  %-60s %s\n" "$(basename $f)" "$(cat $f 2>/dev/null)"
  done

  echo
  echo "== 2. perf 数据里 Python 采样占比 =="
  if [ -f "$R/lh.data" ]; then
    echo "-- libpython 合计 --"
    perf report -i $R/lh.data --stdio -g none --no-children 2>/dev/null \
      | grep "libpython" | awk '{gsub(/%/,"",$1); s+=$1} END{printf "  %.2f%%\n", s}'
    echo "-- 前 15 条 --"
    perf report -i $R/lh.data --stdio -g none --no-children 2>/dev/null | grep "libpython" | head -15
    echo "-- 全部类别前 20 --"
    perf report -i $R/lh.data --stdio -g none --no-children 2>/dev/null | grep -vE "^#|^$" | head -20
  else
    echo "  $R/lh.data 不存在"
  fi

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo; echo "### exit: $rc"; echo "### log: $OUT"; exit "$rc"
