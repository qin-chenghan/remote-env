#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查看 235 TP2 torch 链结果：链日志、3 case trace 文件与大小、
#   以及每个 case 的 bench 结果（若已出）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 TP2 torch 链结果"
  echo

  echo "===== 0. 等待链结束（若还在跑，最多 1200s） ====="
  docker exec "$CT" bash -lc "
    log=\$(ls -t $P/chain_235_tp2_torch_*.log 2>/dev/null | head -1)
    for i in \$(seq 1 40); do
      if ! pgrep -f 'chain_235_tp2_torch.sh' >/dev/null 2>&1; then echo \"chain not running (i=\$i)\; done\"; break; fi
      echo \"[\$(date '+%F %T')] i=\$i still running: \$(tail -1 \$log | cut -c1-110)\"
      sleep 30
    done
  " 2>&1
  echo

  echo "===== 1. 链日志 ====="
  docker exec "$CT" bash -lc "
    log=\$(ls -t $P/chain_235_tp2_torch_*.log 2>/dev/null | head -1)
    echo \"log=\$log\"
    [ -n \"\$log\" ] && { cat \"\$log\"; }
  " 2>&1 | tail -30
  echo

  echo "===== 2. 结果目录与 trace ====="
  docker exec "$CT" bash -lc "
    for d in \$(ls -dt $P/vllmBench-tp2-final/tp2-torch-* 2>/dev/null); do
      echo \"== \$(basename \$d) ==\"
      ls -la \$d | head -12
      for c in \$(ls -d \$d/bs8_* 2>/dev/null); do
        n=\$(find \$c/trace -name '*.pt.trace.json*' 2>/dev/null | wc -l)
        echo \"  \$(basename \$c): trace_files=\$n dir_size=\$(du -sh \$c 2>/dev/null | cut -f1)\"
        ls -la \$c/trace 2>/dev/null | head -6
        echo '  -- bench duration --'
        grep -E 'Benchmark duration|Successful requests|output token throughput|mean_ttft_ms|mean_tpot_ms' \$c/bench.log 2>/dev/null | head -6
      done
    done
  " 2>&1
  echo

  echo "===== 3. 进程 / 端口（应已清理） ====="
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_tp2_torch|vllmBench_lite_torch' | head -3 || echo '无链进程'
    ss -lnt 2>/dev/null | grep -E ':(8848)[[:space:]]' || echo '8848 free'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
  " 2>&1
  echo

  echo "===== 4. 磁盘 ====="
  df -h /home | tail -1
  echo
  echo "### 完成：235 TP2 torch 结果查看"
} 2>&1 | tee "$OUT"
