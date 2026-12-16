#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。测 192->203 通道；并看 activation 里 MODEL_PATH 问题（之前那轮还没跑）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
H203=141.61.11.203
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192->203 通道 + activation MODEL_PATH"

  echo
  echo "===== 1. 192->203 通道 ====="
  timeout 5 bash -c 'cat < /dev/null > /dev/tcp/141.61.11.203/22' 2>&1 && echo "203:22 可达" || echo "203:22 不可达"
  echo "-- 能否免密 ssh 203 --"
  timeout 6 ssh -o BatchMode=yes -o StrictHostKeyChecking=no root@$H203 'echo 免密OK' 2>&1 | head -3

  echo
  echo "===== 2. 容器 activation 里的 MODEL_PATH ====="
  docker exec corex5-py311 bash -lc 'echo "MODEL_PATH=${MODEL_PATH:-未设}"'
  echo "-- /root/.bashrc activation 段（95-135）--"
  docker exec corex5-py311 bash -lc "sed -n '95,140p' /root/.bashrc"
  echo "-- 找 MODEL_PATH 写入处 --"
  docker exec corex5-py311 bash -lc "grep -rn 'MODEL_PATH' /opt/corex311/bin/activate /etc/profile.d/ /etc/environment 2>/dev/null | head"
  echo "-- /etc/environment (宿主) --"
  cat /etc/environment 2>/dev/null | head
  echo "-- 宿主 MODEL_PATH env --"
  echo "MODEL_PATH=${MODEL_PATH:-未设}"

  echo
  echo "===== 3. build_corex.py 用法 + Makefile ====="
  cat "$D/Makefile" 2>/dev/null
  head -40 "$D/build_corex.py" 2>/dev/null
  echo "-- main --"
  grep -nE 'argparse|add_argument|def main|__main__' "$D/build_corex.py" 2>/dev/null | head -12
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
