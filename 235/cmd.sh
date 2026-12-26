#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查看串行复测当前状态：进程/端口、链日志、serial-* 目录与结果、
#   失败 run 的 server.log 尾部。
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
  echo "### 只读：串行复测状态"
  echo

  echo "===== 1. 进程 / 端口 ====="
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_serial_check|vllmBench_lite_.*_tp2' | grep -v pgrep | head -6 || echo '无链进程'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -4
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
  " 2>&1
  echo

  echo "===== 2. 串行链日志（最近 3 份，尾部） ====="
  docker exec "$CT" bash -lc "
    for f in \$(ls -t $P/chain_235_serial_check_*.log 2>/dev/null | head -3); do
      echo \"== \$f\"
      grep -E 'START|END|ABORT|ALL DONE|服务就绪|完成 bs8|ERROR|FATAL|停止本次' \"\$f\" | tail -15
    done
  " 2>&1
  echo

  echo "===== 3. serial-* 目录 ====="
  docker exec "$CT" bash -lc "
    for d in \$(ls -dt $P/vllmBench-tp2/serial-* 2>/dev/null | head -6); do
      echo \"== \$d\"
      ls -la \$d 2>/dev/null | head -8
      [ -f \$d/summary.csv ] && echo '  -- summary --' && cat \$d/summary.csv
      [ -f \$d/host_summary/report.txt ] && echo '  -- FINAL --' && grep -E '^FINAL' \$d/host_summary/report.txt | head -3
    done
  " 2>&1
  echo

  echo "===== 4. 最近失败 run 的 server.log 尾部 ====="
  docker exec "$CT" bash -lc "
    for d in \$(ls -dt $P/vllmBench-tp2/serial-base_1024_* 2>/dev/null | head -2); do
      echo \"== \$d\"
      tail -25 \$d/logs/server.log 2>/dev/null
    done
  " 2>&1
  echo
  echo "### 完成：串行复测状态"
} 2>&1 | tee "$OUT"
