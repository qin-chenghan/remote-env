#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。读 bundle 的 README + install_in_container.sh + deploy_x86.py 用法，确定 192 怎么跑。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
B=/home/z30059427/corex5-py311-x86_64-20261105

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：bundle 使用说明"

  echo
  echo "===== README.md ====="
  cat "$B/README.md" 2>/dev/null

  echo
  echo "===== install_in_container.sh ====="
  cat "$B/install_in_container.sh" 2>/dev/null

  echo
  echo "===== deploy_x86.py 头部（用法/docstring/参数）====="
  head -60 "$B/deploy_x86.py" 2>/dev/null

  echo
  echo "===== verify_corex311.py 头部 ====="
  head -30 "$B/verify_corex311.py" 2>/dev/null

  echo
  echo "===== configure_activation.py 头部 ====="
  head -25 "$B/configure_activation.py" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
