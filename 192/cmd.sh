#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查 192 TP2 timeline 链进度（trace 落盘/后续 case）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：TP2 timeline 链进度"

  echo
  echo "===== 1. chain 日志（尾部 20 行） ====="
  tail -20 "$D/tp2_timeline_chain.log" 2>/dev/null

  echo
  echo "===== 2. 进程 / 端口 / GPU ====="
  docker exec corex5-py311 bash -lc "pgrep -af 'chain_tp2_timeline|vllmBench_lite_final_.*_tp2|api_server|ixsys' | grep -v pgrep | head -5" | cut -c1-150
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 未监听"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4

  echo
  echo "===== 3. 结果目录 / trace 文件 ====="
  ls -la "$D/vllmBench-tp2-final/" 2>/dev/null
  for d in "$D"/vllmBench-tp2-final/tp2-*; do
    [ -d "$d" ] || continue
    echo "--- $(basename "$d") ---"
    for c in "$d"/bs8_*; do
      [ -d "$c" ] || continue
      echo "  $(basename "$c"): json=$(ls "$c"/*.json 2>/dev/null | wc -l) size=$(du -sh "$c" 2>/dev/null | cut -f1)"
      find "$c" -maxdepth 2 \( -name '*.gz' -o -name '*.ptrace' \) -exec ls -la --time-style=+%H:%M:%S {} \; 2>/dev/null | awk '{print "    ", $5, $6, $7}'
    done
    [ -f "$d/manifest.txt" ] && { echo "--- manifest ---"; cat "$d/manifest.txt"; }
    [ -f "$d/config.txt" ] && { echo "--- config ---"; head -8 "$d/config.txt"; }
  done

  echo
  echo "===== 4. 当前 bench 尾部 ====="
  for f in "$D"/vllmBench-tp2-final/tp2-*/bs8_*/bench.log; do
    [ -f "$f" ] || continue
    echo "--- $f"
    tail -c 200 "$f" | tr '\r' '\n' | tail -1
  done
  echo "--- server log 错误行 ---"
  for f in "$D"/vllmBench-tp2-final/tp2-*/logs/server_*.log; do
    [ -f "$f" ] || continue
    grep -nE 'ERROR|Traceback|RuntimeError' "$f" 2>/dev/null | head -3
  done
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
