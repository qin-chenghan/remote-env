#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。pip 是否在推进（site-packages 计数/临时目录/网络连接）+ 完成标志。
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
  echo "### 只读：pip 推进 + 完成标志"

  echo
  echo "===== 1. 进程 ====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,stat,args | grep -E 'install_in_container|pip|verify_corex311|configure_act' | grep -v grep | head"

  echo
  echo "===== 2. 完成标志 ====="
  docker exec "$CT" bash -lc "grep -E '\[done\]|CPython and CoreX|CPU verification passed|verification|ERROR|error:|Traceback' $L 2>/dev/null | tail -10"

  echo
  echo "===== 3. site-packages 进度（包数 + 大小）====="
  docker exec "$CT" bash -lc '
    SP=/opt/corex311/lib/python3.11/site-packages
    echo "包目录数: $(ls -1 $SP 2>/dev/null | wc -l)"
    echo "大小: $(du -sh $SP 2>/dev/null | cut -f1)"
    echo "-- 临时解包/缓存 --"; du -sh /root/.cache/pip /tmp 2>/dev/null | head -3
    echo "-- 最近新增目录 --"; ls -1t $SP 2>/dev/null | head -5
  '

  echo
  echo "===== 4. 日志尾 ====="
  docker exec "$CT" bash -lc "tail -6 $L 2>/dev/null"

  echo
  echo "===== 5. 当前时间（对比日志修改时间）====="
  docker exec "$CT" bash -lc "date '+%T'; ls -l --time-style=+%T $L"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
