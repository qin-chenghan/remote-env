#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。install_in_container 进度（编译/pip 阶段）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
L=/home/qch/env/install_corex311.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：install 进度"

  echo
  echo "===== 1. 进程（看阶段：apt/configure/make/pip/verify）====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,stat,args | grep -E 'install_in_container|apt|dpkg|configure|make|gcc|pip|python3.11|cc1' | grep -v grep | head -12"

  echo
  echo "===== 2. 日志尾 ====="
  docker exec "$CT" bash -lc "tail -25 $L 2>/dev/null"

  echo
  echo "===== 3. 阶段标志 ====="
  docker exec "$CT" bash -lc "ls -ld /opt/python-3.11.6 /opt/corex311 /opt/corex311-manifest 2>/dev/null; ls /opt/corex311/bin/ 2>/dev/null | head -5"

  echo
  echo "===== 4. 是否完成（日志是否有 done/rc）====="
  docker exec "$CT" bash -lc "grep -E '\[done\]|CPython and CoreX|verification|ERROR|error:' $L 2>/dev/null | tail -8"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
