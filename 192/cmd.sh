#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 apt 是否在推进（partial 文件）还是卡死。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：apt 推进判定"

  echo
  echo "===== 1. 进程 ====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,stat,args | grep -E 'apt|dpkg|methods|install_in_container' | grep -v grep | head -15"

  echo
  echo "===== 2. apt 源实际 URI ====="
  docker exec "$CT" bash -lc "grep -E '^(URIs|Suites|Components):' /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null | head -10"

  echo
  echo "===== 3. lists/partial 文件（sizes+time）====="
  docker exec "$CT" bash -lc "ls -la --time-style=+%T /var/lib/apt/lists/partial/ 2>/dev/null | head -20; du -sh /var/lib/apt/lists 2>/dev/null; date +%T"

  echo
  echo "===== 4. 日志尾 ====="
  docker exec "$CT" bash -lc "tail -8 /home/qch/env/install_corex311.log"

  echo
  echo "===== 5. 容器内 /proc 网络连接（看 apt 是否在等某个 IP）====="
  docker exec "$CT" bash -lc "cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk 'NR>1 && \$4==\"01\"' | wc -l; cat /proc/net/tcp 2>/dev/null | awk 'NR>1 && \$4==\"01\"{print \$3}' | head -5"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
