#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。重跑 192 TP2 opt 9case（上次因 8848 端口未释放启动失败）；先清理失败的空目录。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
LOG=$D/tp2_opt_run.log
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重跑 192 TP2 opt 9case"

  echo
  echo "===== 1. 启动前检查 ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  awk '/^processor/{p=$3} /cpu MHz/{if(p>=64 && p<128) print p, $4}' /proc/cpuinfo | awk '{s+=$2; n++} END{if(n)printf "cpu64-127 avg=%.0f MHz\n", s/n}'
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final|api_server' | grep -v pgrep | head -4" || echo "无进程"

  echo
  echo "===== 2. 删除失败的 opt 空目录 ====="
  for d in "$D"/vllmBench-tp2/tp2-opt_*; do
    [ -d "$d" ] || continue
    if [ -f "$d/summary.csv" ] || [ "$(ls "$d"/bs8_*.json 2>/dev/null | wc -l)" -gt 0 ]; then
      echo "保留(有数据): $(basename "$d")"
    else
      echo "删除(无数据): $(basename "$d")"
      rm -rf "$d"
    fi
  done
  ls -la "$D/vllmBench-tp2/"

  echo
  echo "===== 3. 打印 192 base summary + host report ====="
  B=$D/vllmBench-tp2/tp2-base_20261218_175015
  echo "--- base summary.csv ---"
  cat "$B/summary.csv" 2>/dev/null
  echo "--- base host_summary/report.txt 关键行 ---"
  grep -E "^CASE:|^FINAL" "$B/host_summary/report.txt" 2>/dev/null

  echo
  echo "===== 4. 后台启动 opt 9case ====="
  if pgrep -f 'vllmBench_lite_final_opt_tp2|tp2_opt_run' >/dev/null 2>&1; then
    echo "已有 opt 在跑，跳过"
  else
    TID="tp2-opt_$(date +%Y%m%d_%H%M%S)"
    echo "TEST_ID=$TID"
    : > "$LOG"
    docker exec -d corex5-py311 bash -lc "cd $D && TEST_ID=$TID bash ./vllmBench_lite_final_opt_tp2.sh > $LOG 2>&1"
    sleep 15
    echo "-- 进程 --"
    docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench_lite_final_opt_tp2|api_server' | grep -v pgrep | head -4"
    echo "-- 日志头 --"
    tail -12 "$LOG" 2>/dev/null
    echo "进度: docker exec corex5-py311 bash -lc 'tail -f $LOG'"
    echo "结果: $D/vllmBench-tp2/$TID/"
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
