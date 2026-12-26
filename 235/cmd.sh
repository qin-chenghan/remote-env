#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查看 235 TP2 ixsys-opt 进度（nohup 日志、产物、进程、端口）。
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
  echo "### 只读：235 TP2 ixsys-opt 进度"
  echo

  echo "===== 1. nohup 日志 ====="
  docker exec "$CT" bash -lc "tail -25 $P/ixsys_opt_235_nohup.log 2>/dev/null" 2>&1
  echo

  echo "===== 2. 产物目录 ====="
  docker exec "$CT" bash -lc "
    d=\$(ls -dt $P/vllmBench-tp2-final/tp2-ixsys-opt_* 2>/dev/null | head -1)
    echo \"dir=\$d\"
    [ -n \"\$d\" ] && ls -la \$d
    echo '-- per case --'
    for c in \$d/bs8_*; do
      [ -d \"\$c\" ] || continue
      echo \"  \$(basename \$c): \$(ls \$c 2>/dev/null | tr '\n' ' ')\"
      ls -la \$c/*.ptrace 2>/dev/null | awk '{print \"    \$9 \$5\"}'
    done
  " 2>&1
  echo

  echo "===== 3. 进程 / 端口 / GPU ====="
  docker exec "$CT" bash -lc "
    pgrep -af 'vllmBench_lite_ixsys_opt_tp2' | grep -v pgrep | head -3 || echo '无脚本进程'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:100}\";; esac; done | head -3
    ss -lnt 2>/dev/null | grep -E ':(8848)[[:space:]]' || echo '8848 free'
    ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -4
  " 2>&1
  echo
  echo "### 完成：235 ixsys-opt 进度"
} 2>&1 | tee "$OUT"
