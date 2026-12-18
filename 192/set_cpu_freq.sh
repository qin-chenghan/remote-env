#!/usr/bin/env bash
# 192 降频到 2.9GHz（与鲲鹏 920 同频）：对绑核范围 64-127 设 scaling_max_freq=2900000，
# governor 保持 performance。重启后失效（sysfs 临时）。
# 用法（宿主 root）: bash 192/set_cpu_freq.sh [target_khz，默认 2900000]
# 回退: bash 192/set_cpu_freq.sh 3100000  （或 echo 1 > /sys/devices/system/cpu/cpufreq/boost）
set -uo pipefail
TARGET="${1:-2900000}"
CORE_LO="${CORE_LO:-64}"
CORE_HI="${CORE_HI:-127}"

echo "== before =="
for c in 64 96 127; do
  p=/sys/devices/system/cpu/cpu$c/cpufreq
  echo "cpu$c gov=$(cat $p/scaling_governor 2>/dev/null) max=$(cat $p/scaling_max_freq 2>/dev/null) cur=$(cat $p/scaling_cur_freq 2>/dev/null)"
done

fail=0
for c in $(seq "$CORE_LO" "$CORE_HI"); do
  p=/sys/devices/system/cpu/cpu$c/cpufreq
  [ -d "$p" ] || continue
  if ! echo "$TARGET" > "$p/scaling_max_freq" 2>/dev/null; then
    echo "WARN: cpu$c 写 scaling_max_freq=$TARGET 失败"
    fail=$((fail+1))
  fi
done
echo "write fail count=$fail (cores $CORE_LO-$CORE_HI)"

echo "== after =="
for c in 64 96 127; do
  p=/sys/devices/system/cpu/cpu$c/cpufreq
  echo "cpu$c gov=$(cat $p/scaling_governor 2>/dev/null) max=$(cat $p/scaling_max_freq 2>/dev/null) cur=$(cat $p/scaling_cur_freq 2>/dev/null)"
done
echo "--- /proc/cpuinfo cpu64-127 实时 MHz ---"
awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++; if($2>mx)mx=$2; if($2<mn||mn=="")mn=$2} END{if(n)printf "cpu64-127: n=%d avg=%.0f min=%.0f max=%.0f MHz\n", n, s/n, mn, mx}'
echo "--- boost ---"
cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null
