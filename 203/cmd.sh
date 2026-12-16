#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。找 py3.11 建 venv 所需的 vendor 目录 + requirements-py311.txt（供 192 复制流程用）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：找 vendor 目录/requirements-py311"

  echo
  echo "===== 1. 找 corex5-py311 vendor / requirements ====="
  find /home -maxdepth 4 \( -iname 'requirements-py311*' -o -iname 'requirements*.txt' \) 2>/dev/null | grep -iE 'corex|py311|vendor|52211' | head -15
  find /home -maxdepth 5 -type d -iname 'vendor' 2>/dev/null | head -10

  echo
  echo "===== 2. /home/z30059427 附近（32 的 bundle 来源）在 203 有没有 ====="
  ls -ld /home/z30059427 2>/dev/null && ls /home/z30059427 2>/dev/null | head
  find /home -maxdepth 4 -type d -iname 'corex5-py311*' 2>/dev/null | head

  echo
  echo "===== 3. 找 cp311 x86_64 wheel 集合（vendor 式目录）====="
  find /home -maxdepth 6 -type f -iname 'torch-*cp311*x86_64.whl' 2>/dev/null | head -5
  find /home -maxdepth 6 -type f -iname 'requirements*.txt' 2>/dev/null | xargs -r grep -lE 'vllm|torch|triton' 2>/dev/null | head -5

  echo
  echo "===== 4. 203 自己有没有 x86 py3.11 venv 可参考 ====="
  find /home /opt -maxdepth 4 -name 'pyvenv.cfg' 2>/dev/null | while read f; do
    v=$(grep -iE '^version' "$f" 2>/dev/null); echo "$f : $v"
  done | grep -iE '3\.11' | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
