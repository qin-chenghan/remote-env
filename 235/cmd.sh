#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查 235 TP2 opt 启动失败（WorkerProc init failed）的 server.log 根因；看 base 进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
O=$P/vllmBench-tp2/tp2-opt_20261225_161421
B=$P/vllmBench-tp2/tp2-base_20261225_161421

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 TP2 opt 启动失败根因 + base 进度"
  echo

  echo "===== 1. opt server.log 全量错误上下文 ====="
  docker exec "$CT" bash -lc "
    s=$O/logs/server.log
    echo \"lines=\$(wc -l < \$s 2>/dev/null)\"
    echo '-- 首 40 行 --'; head -40 \$s 2>/dev/null
    echo '-- ERROR/Traceback 上下文（各取前后 30 行，整体截 200 行）--'
    grep -n -E 'ERROR|Traceback|Exception|Error|killed|OOM|SIGKILL|Return code' \$s 2>/dev/null | head -30
    echo '-- 末 120 行 --'; tail -120 \$s 2>/dev/null
  " 2>&1 | head -220

  echo
  echo "===== 2. 系统 dmesg / oom / 显存 ====="
  dmesg 2>/dev/null | tail -20
  /usr/local/corex/bin/ixsmi 2>/dev/null | grep -E 'MiB /' | head -6 || ixsmi 2>/dev/null | grep -E 'MiB /' | head -6

  echo
  echo "===== 3. base 进度（8848 仍在跑？） ====="
  docker exec "$CT" bash -lc "
    ls -dt $P/vllmBench-tp2/tp2-base_20261225_161421/*.json 2>/dev/null | wc -l
    ls -l $P/vllmBench-tp2/tp2-base_20261225_161421/host_summary/report.txt $P/vllmBench-tp2/tp2-base_20261225_161421/summary.csv 2>/dev/null
    log=\$(ls -t $P/chain_235_tp2_par_*.log | head -1)
    tail -8 \$log 2>/dev/null
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:120}\";; esac; done
  " 2>&1 | head -30
  echo
  echo "### 完成"
} 2>&1 | tee "$OUT"
