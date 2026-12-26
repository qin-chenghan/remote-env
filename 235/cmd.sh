#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。排查 235 串行复测 base 启动失败（17:04:43 服务退出）原因。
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
  echo "### 只读：串行复测 base 启动失败排查"
  echo

  echo "===== 1. 失败 run 的 server.log 尾部 ====="
  docker exec "$CT" bash -lc "d=\$(ls -dt $P/vllmBench-tp2/serial-base_1024_* 2>/dev/null | head -1); echo dir=\$d; tail -60 \$d/logs/server.log 2>&1" 2>&1
  echo

  echo "===== 2. 串行链日志 ====="
  docker exec "$CT" bash -lc "ls -t $P/chain_235_serial_check_*.log 2>/dev/null | head -1 | xargs -r cat" 2>&1 | tail -40
  echo

  echo "===== 3. 当前进程 / 端口 / GPU ====="
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_serial_check|vllmBench_lite_.*_tp2' | grep -v pgrep | head -5 || echo '无链进程'
    for f in /proc/[0-9]*/cmdline; do pid=\${f#/proc/}; pid=\${pid%/cmdline}; cl=\$(tr '\0' ' ' < \$f 2>/dev/null || true); case \"\$cl\" in *api_server*qwen3-8b-w8a8*) echo \"\$pid \${cl:0:110}\";; esac; done | head -5
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
  " 2>&1
  ( ixsmi 2>/dev/null || /usr/local/corex/bin/ixsmi 2>/dev/null ) | grep -E 'MiB /' | head -6
  echo
  echo "### 完成：启动失败排查"
} 2>&1 | tee "$OUT"
