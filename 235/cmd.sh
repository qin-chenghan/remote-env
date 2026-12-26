#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。阻塞监控 235 TP2 torch 链（base→opt，3 case），最多 2400s；
#   结束标记出现或链进程退出即停，打印链日志尾部 + trace 产物大小。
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
  echo "### 阻塞监控：等 235 TP2 torch 链结束（最多 2400s）"
  echo

  docker exec "$CT" bash -lc "
    log=\$(ls -t $P/chain_235_tp2_torch_*.log 2>/dev/null | head -1)
    echo \"log=\$log\"
    for i in \$(seq 1 240); do
      if grep -q '=== 235 TP2 torch 全部结束 ===' \"\$log\" 2>/dev/null; then echo \"DONE i=\$i\"; break; fi
      if ! pgrep -f 'chain_235_tp2_torch.sh' >/dev/null 2>&1; then echo \"CHAIN_EXITED i=\$i\"; break; fi
      if [ \$((i % 2)) -eq 0 ]; then
        echo \"[\$(date '+%F %T')] i=\$i \$(grep -c '完成 bs8_' \"\$log\" 2>/dev/null) cases_done | \$(tail -1 \"\$log\" | cut -c1-120)\"
      fi
      sleep 10
    done
    echo '===== chain log 尾部 ====='
    tail -25 \"\$log\" 2>/dev/null
    echo '===== 结果目录 ====='
    for d in \$(ls -dt $P/vllmBench-tp2-final/tp2-torch-* 2>/dev/null); do
      echo \"== \$(basename \$d) ==\"
      for c in \$(ls -d \$d/bs8_* 2>/dev/null); do
        n=\$(find \$c/trace -name '*.pt.trace.json*' 2>/dev/null | wc -l)
        echo \"  \$(basename \$c): trace_files=\$n size=\$(du -sh \$c 2>/dev/null | cut -f1)\"
      done
    done
  " 2>&1
  echo
  echo "### 完成：监控退出"
} 2>&1 | tee "$OUT"
