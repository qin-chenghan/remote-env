#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查续跑 install 进度（勿再启动 pip）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
L=/home/qch/env/resume_corex311.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：续跑进度"

  echo
  echo "===== 1. 进程 ====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,args | grep -E 'resume_corex311|pip|verify_corex311|configure_act' | grep -v grep | head"

  echo
  echo "===== 2. 完成标志 ====="
  docker exec "$CT" bash -lc "grep -nE '\[resume|pip check|verify|verification|activation|ERROR|error:|Traceback|Successfully installed' $L 2>/dev/null | tail -12"

  echo
  echo "===== 3. 已装 dist-info 数（目标 ~180+14）====="
  docker exec "$CT" bash -lc "ls -d /opt/corex311/lib/python3.11/site-packages/*.dist-info 2>/dev/null | wc -l"

  echo
  echo "===== 4. 日志尾 ====="
  docker exec "$CT" bash -lc "tail -12 $L 2>/dev/null"

  echo
  echo "===== 5. manifest / verification 产物 ====="
  docker exec "$CT" bash -lc "ls -l /opt/corex311-manifest 2>/dev/null; ls -l /opt/corex311/corex311-cpu-verification.json 2>/dev/null"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
