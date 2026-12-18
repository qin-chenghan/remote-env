#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。修降频：先关 boost，查可用频点，设到 ~2.9GHz。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：降频修正（关 boost + 查频点）"

  echo
  echo "===== 1. 当前状态 ====="
  for c in 64 96 127; do
    p=/sys/devices/system/cpu/cpu$c/cpufreq
    echo "cpu$c gov=$(cat $p/scaling_governor) max=$(cat $p/scaling_max_freq) cur=$(cat $p/scaling_cur_freq) boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  done
  echo "--- 可用频点 ---"
  cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_available_frequencies 2>/dev/null || echo "(无 available_frequencies)"
  echo "--- 驱动 / pstate ---"
  cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_driver 2>/dev/null
  cat /sys/devices/system/cpu/amd_pstate/status 2>/dev/null || echo "(无 amd_pstate)"
  echo "--- cmdline amd_pstate ---"
  cat /proc/cmdline | tr ' ' '\n' | grep -i pstate || echo "(cmdline 无 amd_pstate)"
  echo "--- /etc/default/grub 里的 amd_pstate ---"
  grep -n "amd_pstate" /etc/default/grub 2>/dev/null || echo "(无)"

  echo
  echo "===== 2. 关 boost ====="
  echo 0 > /sys/devices/system/cpu/cpufreq/boost 2>&1 && echo "boost 已设 0" || echo "写 boost 失败"
  cat /sys/devices/system/cpu/cpufreq/boost
  sleep 1
  for c in 64 96 127; do
    p=/sys/devices/system/cpu/cpu$c/cpufreq
    echo "cpu$c max=$(cat $p/scaling_max_freq) cur=$(cat $p/scaling_cur_freq)"
  done

  echo
  echo "===== 3. 设 max_freq 到最接近 2.9GHz 的可用档 ====="
  # 选 available_frequencies 中最接近 2900000 的档（或直接写 2900000 若可用）
  AVAIL=$(cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_available_frequencies 2>/dev/null | tr ' ' '\n' | sort -n | tr '\n' ' ')
  echo "avail: $AVAIL"
  TARGET=2900000
  if echo " $AVAIL " | grep -q " 2900000 "; then TARGET=2900000
  elif [ -n "$AVAIL" ]; then TARGET=$(echo "$AVAIL" | tr ' ' '\n' | awk -v t=2900000 'BEGIN{best=0;bd=1e9}{d=($1>t?$1-t:t-$1); if(d<bd){bd=d;best=$1}}END{print best}')
  fi
  echo "chosen TARGET=$TARGET"
  for c in $(seq 64 127); do echo "$TARGET" > /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq 2>/dev/null || true; done
  sleep 1
  for c in 64 96 127; do
    p=/sys/devices/system/cpu/cpu$c/cpufreq
    echo "cpu$c max=$(cat $p/scaling_max_freq) cur=$(cat $p/scaling_cur_freq)"
  done

  echo
  echo "===== 4. 实测 MHz ====="
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: n=%d avg=%.0f min=%.0f max=%.0f MHz\n", n, s/n, mn, mx}'
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
