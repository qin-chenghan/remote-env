#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 235 TP2 base/opt 并行链进度。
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
  echo "### 只读：235 TP2 并行链进度"
  echo

  echo "===== 1. 链日志 ====="
  docker exec "$CT" bash -lc "
    log=\$(ls -t $P/chain_235_tp2_par_*.log 2>/dev/null | head -1)
    echo \"log=\$log\"
    [ -n \"\$log\" ] && { grep -E 'START|END|rc=|全部完成|=== parallel|服务就绪' \"\$log\" | tail -14; echo '-- tail --'; tail -10 \"\$log\"; }
  " 2>&1

  echo
  echo "===== 2. 结果目录 ====="
  docker exec "$CT" bash -lc "
    for d in \$(ls -dt $P/vllmBench-tp2/tp2-*_20261225_162654 2>/dev/null); do
      echo \"== \$(basename \$d) ==\"
      echo \"  json=\$(ls \$d/*.json 2>/dev/null | wc -l)  summary=\$(ls \$d/summary.csv 2>/dev/null | wc -l)  host=\$(ls \$d/host_summary/report.txt 2>/dev/null | wc -l)\"
      ls -t \$d/*.json 2>/dev/null | head -3 | xargs -r -n1 basename
    done
  " 2>&1

  echo
  echo "===== 3. 进程 / 端口 ====="
  docker exec "$CT" bash -lc "
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:130}\";; esac; done
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '无监听'
    pgrep -af 'chain_235_tp2_parallel|vllmBench_lite_.*_tp2.sh' | head -5 || true
  " 2>&1

  echo
  echo "===== 4. 生效证据（opt 侧） ====="
  docker exec "$CT" bash -lc "
    d=$P/vllmBench-tp2/tp2-opt_20261225_162654
    s=\$d/logs/server.log
    [ -f \"\$s\" ] || { echo 'no server.log'; exit 0; }
    for pat in 'PREFILL_FUSE plugin enabled' 'QKKV_FUSE plugin enabled' 'Compact token graph status=ready' 'Host opt modes='; do
      printf '%-40s %s\n' \"\$pat\" \"\$(grep -c \"\$pat\" \$s 2>/dev/null)\"
    done
    echo \"hugetext reports: \$(ls \$d/hugetext 2>/dev/null | wc -l)\"
    echo '-- opt errors --'; grep -E 'ERROR|Traceback' \$s 2>/dev/null | tail -5
    echo '-- base errors --'
    grep -E 'ERROR|Traceback' $P/vllmBench-tp2/tp2-base_20261225_162654/logs/server.log 2>/dev/null | tail -5
  " 2>&1

  echo
  echo "### 完成：235 TP2 并行进度"
} 2>&1 | tee "$OUT"
