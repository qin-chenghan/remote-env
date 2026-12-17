#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 CPU 频点/governor（与 32 的 2.9GHz performance 对比）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：CPU 频率/governor"

  echo
  echo "===== 1. lscpu 频率行 ====="
  lscpu | grep -iE "^CPU\(s\):|Model name|^CPU MHz|MHz|scaling|BogoMIPS|Virtualization|Socket|Core|Thread|NUMA node" 

  echo
  echo "===== 2. 代表性核的 cpufreq ====="
  for c in 64 96 127 0; do
    echo "-- cpu$c --"
    for f in scaling_governor scaling_cur_freq scaling_min_freq scaling_max_freq cpuinfo_max_freq cpuinfo_min_freq energy_performance_preference; do
      p="/sys/devices/system/cpu/cpu$c/cpufreq/$f"
      [ -r "$p" ] && echo "$f=$(cat $p)"
    done
  done
  echo "-- cpufreq 驱动 --"
  cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_driver 2>/dev/null || echo "无 cpufreq 目录"
  echo "-- 全局 boost / amd_pstate --"
  cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null
  ls /sys/devices/system/cpu/amd_pstate 2>/dev/null
  cat /sys/devices/system/cpu/amd_pstate/status 2>/dev/null

  echo
  echo "===== 3. /proc/cpuinfo MHz 抽样（64-127 区间）====="
  grep -m 8 "cpu MHz" /proc/cpuinfo
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: n=%d avg=%.0f min=%.0f max=%.0f MHz\n", n, s/n, mn, mx}'

  echo
  echo "===== 4. 是否有采集在跑（负载状态） ====="
  pgrep -af 'vllmBench_lite_final|api_server' | head -3 || echo "无采集进程"
  uptime
  echo "-- 若采集在跑，再采一次 64-127 实时 MHz --"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127 实时: avg=%.0f min=%.0f max=%.0f MHz\n", s/n, mn, mx}'

  echo
  echo "===== 5. 内核调频参数 ====="
  cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_governor 2>/dev/null
  echo "--- governor 分布（所有在线 cpu）---"
  for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do cat "$g" 2>/dev/null; done | sort | uniq -c
  echo "--- cur_freq 分布（64-127 抽样）---"
  for c in 64 80 96 112 127; do echo "cpu$c=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq 2>/dev/null)"; done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
