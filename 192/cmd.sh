#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 liblitehost 构建方式 + 容器 activation 里的 MODEL_PATH/env。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：构建 liblitehost + activation env"

  echo
  echo "===== 1. Makefile ====="
  cat "$D/Makefile" 2>/dev/null

  echo
  echo "===== 2. build_corex.py 用法（头部 + main）====="
  head -50 "$D/build_corex.py" 2>/dev/null
  echo "-- main/argparse --"
  grep -nE 'argparse|add_argument|def main|__main__|subprocess|gcc|g\+\+|cc ' "$D/build_corex.py" 2>/dev/null | head -20

  echo
  echo "===== 3. liblitehost.build.json（上次怎么编的）====="
  cat "$D/liblitehost.build.json" 2>/dev/null | head -40

  echo
  echo "===== 4. 容器 activation 里的 MODEL_PATH / 环境 ====="
  docker exec corex5-py311 bash -lc 'echo "MODEL_PATH=${MODEL_PATH:-未设}"; echo "COREX_MODEL_PATH=${COREX_MODEL_PATH:-未设}"'
  echo "-- /root/.bashrc 里 activation 段 --"
  docker exec corex5-py311 bash -lc "sed -n '95,130p' /root/.bashrc 2>/dev/null"
  echo "-- configure_activation 写的东西（找 MODEL_PATH）--"
  grep -rnE 'MODEL_PATH|COREX_MODEL' /opt/corex311/bin/activate /etc/profile.d/*.sh 2>/dev/null | head
  docker exec corex5-py311 bash -lc "grep -rnE 'MODEL_PATH' /opt/corex311/bin/activate /etc/profile.d/ 2>/dev/null | head"

  echo
  echo "===== 5. 192 上实际的模型路径 ====="
  ls -ld /home/models/Qwen3-32B-W8A8 2>/dev/null
  ls -ld /home/model 2>/dev/null || echo "无 /home/model"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
