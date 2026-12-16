#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。比对多个 litehost_perf.zip 的内容清单，确认哪个是原版。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：比对 litehost_perf.zip 内容"

  for f in \
    /home/z30059427/litehost_perf.zip \
    /home/z00992651/litehost_perf.zip \
    /home/qch/transfer/litehost_perf.zip ; do
    echo
    echo "########## $f ##########"
    ls -lh "$f" 2>/dev/null
    echo "-- 文件数 --"; unzip -l "$f" 2>/dev/null | tail -1
    echo "-- 清单（前 40）--"
    unzip -l "$f" 2>/dev/null | head -45
  done

  echo
  echo "===== 对比：md5 是否不同 ====="
  md5sum /home/z30059427/litehost_perf.zip /home/z00992651/litehost_perf.zip /home/qch/transfer/litehost_perf.zip 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
