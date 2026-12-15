#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $(basename "$DIR")"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：读 PGO-LTO优化.md 全文"
  F='/home/qch/transfer/PGO-LTO优化.md'
  if [ -f "$F" ]; then
    wc -lc "$F"
    echo "===== FILE BEGIN ====="
    cat "$F"
    echo "===== FILE END ====="
  else
    echo "不存在: $F"
    ls -la /home/qch/transfer/ | head -20
  fi
} 2>&1 | tee "$OUT"
printf '\n### exit: %s\n' "${PIPESTATUS[0]}" | tee -a "$OUT"
echo "结果已写入: $OUT"
