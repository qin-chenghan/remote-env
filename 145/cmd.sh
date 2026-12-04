#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。回传 145 宿主 /home/qch/docs/opt 下的文档全文
#       （预期 4 个：1 个 .md、1 个 .txt、2 个 .py），不做任何其他操作。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo

  echo "== 清单 =="
  ls -la /home/qch/docs/opt 2>&1
  for f in /home/qch/docs/opt/*; do
    [ -f "$f" ] || continue
    printf '%s  ' "$f"; wc -lc < "$f"
  done

  for f in /home/qch/docs/opt/*; do
    [ -f "$f" ] || continue
    echo
    echo "===== FILE: $f ====="
    cat "$f"
    echo "===== EOF: $f ====="
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
