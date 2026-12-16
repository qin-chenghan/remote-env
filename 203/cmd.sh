#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。看 /home/z30059427/corex5-py311-x86_64-20261105 全貌（vendor wheel 清单 + requirements + 是否有现成 venv）。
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
  echo "### 只读：corex5-py311-x86_64 bundle 全貌"

  echo
  echo "===== 1. 顶层 ====="
  ls -la "$B" 2>/dev/null
  echo "-- 各子项大小 --"; du -sh "$B"/* 2>/dev/null | sort -h

  echo
  echo "===== 2. vendor 下 wheel 清单 ====="
  ls -la "$B/vendor" 2>/dev/null | grep -iE '\.whl' | awk '{print $5, $9}' | sort -h | tail -40
  echo "-- wheel 总数 --"; ls "$B/vendor"/*.whl 2>/dev/null | wc -l

  echo
  echo "===== 3. requirements.txt 内容 ====="
  cat "$B/requirements.txt" 2>/dev/null | head -60

  echo
  echo "===== 4. 是否有现成 /opt/corex311 或 python311 (bundle 里) ====="
  ls -ld "$B"/python* "$B"/corex311* "$B"/*.tar* 2>/dev/null | head

  echo
  echo "===== 5. bundle 大小（决定 scp 量）====="
  du -sh "$B" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
