#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 install/pip 是否结束/失败，日志尾部 + 剩余步骤。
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
  echo "### 只读：install 结束状态"

  echo
  echo "===== 1. 进程（全部 install 相关）====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,args | grep -E 'install_in_container|pip|python3.11|verify_corex311|configure_act' | grep -v grep | head"

  echo
  echo "===== 2. 日志尾（最后 40 行）====="
  docker exec "$CT" bash -lc "tail -40 $L 2>/dev/null"

  echo
  echo "===== 3. 完成/错误标志 ====="
  docker exec "$CT" bash -lc "grep -nE '\[done\]|\[start\]|CPython and CoreX|verification passed|ERROR|error:|Traceback|Refusing|failed|Killed' $L 2>/dev/null | tail -15"

  echo
  echo "===== 4. venv 现存包（dist-info）====="
  docker exec "$CT" bash -lc '
    /opt/corex311/bin/python -V 2>&1
    /opt/corex311/bin/python -m pip list 2>/dev/null | wc -l
    /opt/corex311/bin/python -m pip list 2>/dev/null | head -25
  '

  echo
  echo "===== 5. 目录状态 ====="
  docker exec "$CT" bash -lc "ls -ld /opt/corex311 /opt/corex311-manifest 2>/dev/null; ls /opt/corex311-manifest 2>/dev/null | head"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
