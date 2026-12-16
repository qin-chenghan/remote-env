#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 install_in_container.sh 进度（是否卡在 apt）。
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
  echo "===== 1. 容器内进程 ====="
  docker exec "$CT" bash -lc "pgrep -af 'install_in_container|apt|dpkg|configure|make|pip|python3.11' | grep -v pgrep | head -15"

  echo
  echo "===== 2. 全量日志 ====="
  docker exec "$CT" bash -lc "cat $L 2>/dev/null | tail -40"

  echo
  echo "===== 3. 是否卡 apt（看进程状态/最近修改）====="
  docker exec "$CT" bash -lc "ls -l --time-style=+%T $L; date +%T; ps -eo pid,etime,stat,args | grep -E 'apt|dpkg' | grep -v grep | head"

  echo
  echo "===== 4. 容器内 /opt 现状 ====="
  docker exec "$CT" bash -lc "ls -ld /opt/python-3.11.6 /opt/corex311 2>/dev/null; ls -1 /opt 2>/dev/null"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
