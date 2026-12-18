#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。重启后检查 cmdline/pstate/ACS，并把 CPU 设到 2.9GHz。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重启后检查 + 设 2.9GHz"

  echo
  echo "===== 1. 重启后 cmdline ====="
  cat /proc/cmdline
  echo "--- uptime ---"
  uptime
  for p in disable_acs_redir amd_pstate; do
    if grep -q "$p" /proc/cmdline; then echo "OK: $p in cmdline"; else echo "MISS: $p not in cmdline"; fi
  done
  echo "--- disable_acs_redir 完整值（是否含全部 8 个口） ---"
  grep -oE 'disable_acs_redir="?[^ ]+' /proc/cmdline || true

  echo
  echo "===== 2. 调频驱动 / pstate ====="
  cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_driver 2>/dev/null
  cat /sys/devices/system/cpu/amd_pstate/status 2>/dev/null || echo "(无 amd_pstate status)"
  echo "--- available freqs ---"
  cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_available_frequencies 2>/dev/null | tr ' ' '\n' | head -5
  echo "... count: $(cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_available_frequencies 2>/dev/null | wc -w)"
  for c in 64 96 127; do
    p=/sys/devices/system/cpu/cpu$c/cpufreq
    echo "cpu$c gov=$(cat $p/scaling_governor) max=$(cat $p/scaling_max_freq) cur=$(cat $p/scaling_cur_freq) boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  done

  echo
  echo "===== 3. ACS 状态（期望全 -） ====="
  for d in 82:00.0 82:04.0 84:00.0 87:00.0 e2:00.0 e2:04.0 e4:00.0 e7:00.0; do
    echo -n "$d: "; lspci -vvv -s $d 2>/dev/null | grep -i "ACSCtl" | head -1 | sed 's/^[[:space:]]*//'
  done
  echo "--- ixsmi topo ---"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi topo -m 2>&1 | head -8

  echo
  echo "===== 4. 设 CPU 2.9GHz ====="
  echo 0 > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || echo "(boost 写失败/无)"
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  # 若支持细频点，设 2900000；否则按可用档选最接近
  AVAIL=$(cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_available_frequencies 2>/dev/null | tr ' ' '\n' | sort -n | tr '\n' ' ')
  echo "avail: $AVAIL"
  TARGET=2900000
  if echo " $AVAIL " | grep -q " 2900000 "; then TARGET=2900000
  elif [ -n "$AVAIL" ]; then TARGET=$(echo "$AVAIL" | tr ' ' '\n' | awk -v t=2900000 'BEGIN{best=0;bd=1e9}{d=($1>t?$1-t:t-$1); if(d<bd){bd=d;best=$1}}END{print best}')
  fi
  echo "TARGET=$TARGET"
  for c in $(seq 64 127); do echo "$TARGET" > /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq 2>/dev/null || true; done
  sleep 1
  for c in 64 96 127; do
    p=/sys/devices/system/cpu/cpu$c/cpufreq
    echo "cpu$c gov=$(cat $p/scaling_governor) max=$(cat $p/scaling_max_freq) cur=$(cat $p/scaling_cur_freq)"
  done
  echo "--- 实测 MHz ---"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: n=%d avg=%.0f min=%.0f max=%.0f MHz\n", n, s/n, mn, mx}'

  echo
  echo "===== 5. 其他状态 ====="
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  pgrep -af 'vllmBench|api_server|bench serve' | grep -v pgrep | head -3 || echo "无采集进程"
  ls -la /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
