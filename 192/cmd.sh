#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。续跑进度量化：line 号 / 已下载包数 / 缓存大小。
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
  echo "### 只读：续跑进度(量化)"

  echo
  echo "===== 1. 进度一行看 ====="
  docker exec "$CT" bash -lc '
    L=/home/qch/env/resume_corex311.log
    echo "进程: $(pgrep -f "pip install.*requirements" >/dev/null && echo RUNNING || echo STOPPED)"
    echo "requirements 行号(最大): $(grep -oP "requirements.txt \(line \K[0-9]+" $L 2>/dev/null | sort -n | tail -1) / 180"
    echo "已 Collecting 包数: $(grep -c "^Collecting " $L 2>/dev/null)"
    echo "已下载完包数: $(grep -c "^  Downloading " $L 2>/dev/null)"
    echo "dist-info 数: $(ls -d /opt/corex311/lib/python3.11/site-packages/*.dist-info 2>/dev/null | wc -l)"
    echo "日志最后修改: $(date -r $L +%T 2>/dev/null)  现在: $(date +%T)"
  '

  echo
  echo "===== 2. 阶段标志 ====="
  docker exec "$CT" bash -lc "grep -nE '\[resume|Installing collected|Successfully installed|pip check|verification|resume done|ERROR|Traceback' $L 2>/dev/null | tail -8"

  echo
  echo "===== 3. 日志真正尾部（压缩掉 \r 进度条）====="
  docker exec "$CT" bash -lc "tail -c 4000 $L 2>/dev/null | tr '\r' '\n' | grep -vE '^\s*$' | tail -7"

  echo
  echo "===== 4. 产物 ====="
  docker exec "$CT" bash -lc "ls -l /opt/corex311/corex311-cpu-verification.json /opt/corex311-manifest 2>/dev/null"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
