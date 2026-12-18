#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 TP2 base 运行进度 + /boot/grub2/grub.cfg 是否也含 amd_pstate。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：TP2 进度 + grub2 检查"

  echo
  echo "===== 1. TP2 进程 ====="
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_base_tp2|api_server' | grep -v pgrep" | head -8 || echo "无进程"

  echo
  echo "===== 2. 运行日志（尾部） ====="
  tail -25 "$D/tp2_base_run.log" 2>/dev/null

  echo
  echo "===== 3. 结果目录 ====="
  ls -la "$D/vllmBench-tp2/" 2>/dev/null
  for d in "$D"/vllmBench-tp2/tp2-base_*; do
    [ -d "$d" ] || continue
    echo "--- $d ---"
    ls "$d" | head -20
    find "$d" -name '*.json' -o -name '*.csv' 2>/dev/null | head -5
  done

  echo
  echo "===== 4. grub2 里的 amd_pstate ====="
  grep -n "amd_pstate" /boot/grub2/grub.cfg 2>/dev/null | head -3 || echo "(无)"

  echo
  echo "===== 5. CPU / 端口 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++} END{if(n)printf "cpu64-127 avg=%.0f MHz\n", s/n}'
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
