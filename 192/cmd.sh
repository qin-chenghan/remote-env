#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 TP2 base 是否正常启动、进度。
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
  echo "### 只读：TP2 base 进度"

  echo
  echo "===== 1. 进程 / 端口 / GPU ====="
  docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final_.*_tp2|api_server' | grep -v pgrep | head -6"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 未监听"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4

  echo
  echo "===== 2. chain 日志尾部 ====="
  tail -20 "$D/tp2_chain_run.log" 2>/dev/null

  echo
  echo "===== 3. 结果目录 ====="
  ls -la "$D/vllmBench-tp2/" 2>/dev/null
  for d in "$D"/vllmBench-tp2/tp2-*; do
    [ -d "$d" ] || continue
    echo "--- $(basename "$d") ---"
    ls "$d" | head -20
    find "$d" -maxdepth 2 -name '*.json' 2>/dev/null | head -12
    [ -f "$d/summary.csv" ] && cat "$d/summary.csv"
  done

  echo
  echo "===== 4. server.log 尾部（错误检查） ====="
  CUR=$(ls -dt $D/vllmBench-tp2/tp2-base_* 2>/dev/null | head -1)
  grep -nE 'ERROR|Traceback|RuntimeError|Wrong' "$CUR/logs/server.log" 2>/dev/null | head -10 || echo "(无错误行)"
  tail -8 "$CUR/logs/server.log" 2>/dev/null
  echo "--- litehost 日志 ---"
  ls "$CUR/logs/" 2>/dev/null
  tail -5 "$CUR/logs/bench_"*.log 2>/dev/null | tail -20
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
