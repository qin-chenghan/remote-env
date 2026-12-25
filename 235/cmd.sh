#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 235 TP2 串行链进度（冒烟→base→opt）。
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
  echo "### 只读：235 TP2 串行链进度"
  echo

  echo "===== 1. 链日志 ====="
  docker exec "$CT" bash -lc "
    log=\$(ls -t $P/chain_235_tp2_*.log 2>/dev/null | head -1)
    echo \"log=\$log\"
    [ -n \"\$log\" ] && { grep -E 'START|END|全部完成|=== chain' \"\$log\" | tail -12; echo '-- tail --'; tail -8 \"\$log\"; }
  " 2>&1

  echo
  echo "===== 2. 结果目录 / 完成数 ====="
  docker exec "$CT" bash -lc "
    for d in \$(ls -dt $P/vllmBench-tp2/* 2>/dev/null | head -3); do
      echo \"== \$d ==\"
      echo \"  json=\$(ls \$d/*.json 2>/dev/null | wc -l)  summary=\$(ls \$d/summary.csv 2>/dev/null | wc -l)\"
    done
  " 2>&1

  echo
  echo "===== 3. 进程 ====="
  docker exec "$CT" bash -lc "pgrep -af 'chain_235_tp2|vllmBench_lite_.*tp2|api_server' | head -6 || echo '无进程（可能已结束）'" 2>&1

  echo
  echo "===== 4. 当前 server.log 生效证据（若已生成） ====="
  docker exec "$CT" bash -lc "
    d=\$(ls -dt $P/vllmBench-tp2/* 2>/dev/null | head -1)
    [ -z \"\$d\" ] && exit 0
    s=\$d/logs/server.log
    [ -f \"\$s\" ] || exit 0
    for pat in 'PREFILL_FUSE plugin enabled' 'QKKV_FUSE plugin enabled' 'Compact token graph status=ready' 'Host opt modes='; do
      printf '%-40s %s\n' \"\$pat\" \"\$(grep -c \"\$pat\" \$s 2>/dev/null)\"
    done
    echo \"hugetext reports: \$(ls \$d/hugetext 2>/dev/null | wc -l)\"
    echo '-- server.log errors --'
    grep -E 'ERROR|Traceback' \$s 2>/dev/null | tail -5
  " 2>&1

  echo
  echo "### 完成：235 TP2 进度检查"
} 2>&1 | tee "$OUT"
