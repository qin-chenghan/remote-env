#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查 192 TP2 timeline 链进度 + 运行中频率采样。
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
  echo "### 只读：TP2 timeline 链进度"

  echo
  echo "===== 1. chain 日志 ====="
  cat "$D/tp2_timeline_chain.log" 2>/dev/null | tail -25

  echo
  echo "===== 2. 进程 / 端口 / GPU ====="
  docker exec corex5-py311 bash -lc "pgrep -af 'chain_tp2_timeline|vllmBench_lite_final_.*_tp2|api_server|ixsys' | grep -v pgrep | head -5" | cut -c1-160
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 未监听"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4

  echo
  echo "===== 3. 结果目录 ====="
  ls -la "$D/vllmBench-tp2-final/" 2>/dev/null
  for d in "$D"/vllmBench-tp2-final/tp2-*; do
    [ -d "$d" ] || continue
    echo "--- $(basename "$d") ---"
    for c in "$d"/bs8_*; do
      [ -d "$c" ] || continue
      echo "  $(basename "$c"): json=$(ls "$c"/*.json 2>/dev/null | wc -l) trace_files=$(find "$c" -name '*.gz' -o -name '*.ptrace' 2>/dev/null | wc -l) size=$(du -sh "$c" 2>/dev/null | cut -f1)"
    done
    du -sh "$d" 2>/dev/null
    [ -f "$d/manifest.txt" ] && cat "$d/manifest.txt"
  done

  echo
  echo "===== 4. 当前 bench 进度 ====="
  for f in "$D"/vllmBench-tp2-final/tp2-*/bs8_*/bench.log; do
    [ -f "$f" ] || continue
    echo "--- $f"
    tail -c 250 "$f" | tr '\r' '\n' | tail -2
  done

  echo
  echo "===== 5. 运行中频率（每 2s×5） ====="
  for i in 1 2 3 4 5; do
    vals=$(awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print $4}' /proc/cpuinfo)
    echo "$(date '+%H:%M:%S') | $(echo "$vals" | awk '{s+=$1;n++} END{if(n)printf "avg=%.0f MHz", s/n}')"
    sleep 2
  done
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
