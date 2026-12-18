#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（删除失败的多余目录）+ 只读检查 TP2 运行状态。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
R=$D/vllmBench-tp2
LOG=$D/tp2_base_run.log
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：删多余目录 + 只读检查 TP2 状态"

  echo
  echo "===== 1. 宿主进程 ====="
  pgrep -af 'vllmBench_lite_final_base_tp2|api_server|light_host_worker|bench_driver|lhctl' | grep -v pgrep | head -10 || echo "(无)"
  echo "--- 容器内 ---"
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_base_tp2|api_server|light_host_worker|bench_driver' | grep -v pgrep" | head -10 || echo "(无)"

  echo
  echo "===== 2. 端口 / GPU 进程 ====="
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 未监听"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  ls /usr/local/corex*/bin/ixsmi /usr/local/corex/bin/ixsmi 2>/dev/null
  IXSMI=$(ls /usr/local/corex-5.0.0/bin/ixsmi /usr/local/corex/bin/ixsmi 2>/dev/null | head -1)
  echo "IXSMI=$IXSMI"
  [ -n "$IXSMI" ] && { "$IXSMI" --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -6; "$IXSMI" --query-compute-apps=pid,process_name,used_memory --format=csv,noheader 2>&1 | head -10; }

  echo
  echo "===== 3. 日志 ====="
  echo "--- run log tail ---"
  tail -20 "$LOG" 2>/dev/null
  CUR=$(ls -dt $R/tp2-base_* 2>/dev/null | head -1)
  echo "--- 当前目录: $CUR ---"
  ls -la "$CUR" 2>/dev/null
  echo "--- server.log tail ---"
  tail -15 "$CUR/logs/server.log" 2>/dev/null
  echo "--- 结果文件 ---"
  find "$CUR" -maxdepth 2 -type f \( -name '*.json' -o -name '*.csv' -o -name '*.jsonl' -o -name '*.log' \) 2>/dev/null | head -20

  echo
  echo "===== 4. 删除多余目录（只删没有进程在用的旧目录） ====="
  for d in $R/tp2-base_*; do
    [ -d "$d" ] || continue
    tid=$(basename "$d")
    if pgrep -f "$tid" >/dev/null 2>&1; then
      echo "保留（有进程在用）: $tid"
    elif [ "$d" = "$CUR" ]; then
      echo "保留（最新目录）: $tid"
    else
      echo "删除: $tid"
      rm -rf "$d"
    fi
  done
  echo "--- 剩余 ---"
  ls -la "$R" 2>/dev/null

  echo
  echo "===== 5. CPU / 负载 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++} END{if(n)printf "cpu64-127 avg=%.0f MHz\n", s/n}'
  uptime
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
