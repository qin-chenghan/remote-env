#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。在 opt 运行中采样绑核 64-127 的真实频率（/proc/cpuinfo + scaling_cur_freq + time_in_state）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：运行中采样真实频率"

  echo
  echo "===== 1. 当前 opt 进程/负载 ====="
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_opt_tp2|api_server' | grep -v pgrep | head -2"
  uptime

  echo
  echo "===== 2. 配置（driver/governor/max/boost） ====="
  for f in scaling_driver scaling_governor scaling_max_freq scaling_min_freq; do echo -n "cpu64 $f="; cat /sys/devices/system/cpu/cpu64/cpufreq/$f 2>/dev/null; done
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  echo "--- time_in_state 是否存在 ---"
  ls /sys/devices/system/cpu/cpu64/cpufreq/ | grep -i stat || echo "(无 stats 目录)"
  ls /sys/devices/system/cpu/cpufreq/ | grep -i stat || echo "(无全局 stats)"
  cat /sys/devices/system/cpu/cpu64/cpufreq/stats/time_in_state 2>/dev/null | head -5

  echo
  echo "===== 3. 运行中采样（每 2s 一次，共 10 次） ====="
  for i in $(seq 1 10); do
    ts=$(date '+%H:%M:%S')
    vals=$(awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print $4}' /proc/cpuinfo)
    avg=$(echo "$vals" | awk '{s+=$1;n++; if($1>mx)mx=$1; if($1<mn||mn=="")mn=$1} END{if(n)printf "avg=%.0f min=%.0f max=%.0f", s/n, mn, mx}')
    cur=$(cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_cur_freq 2>/dev/null)
    load=$(awk '{print $1}' /proc/loadavg)
    echo "$ts | cpuinfo64-127 $avg | scaling_cur=$cur | load=$load"
    sleep 2
  done

  echo
  echo "===== 4. opt 结果进度 ====="
  D=/home/qch/scripts/litehost_perf
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do [ -d "$d" ] && echo "$(basename "$d"): $(ls "$d"/bs8_*.json 2>/dev/null | wc -l) json, summary=$([ -f "$d/summary.csv" ] && echo yes || echo no)"; done
  tail -3 "$D/tp2_opt_run.log" 2>/dev/null
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
