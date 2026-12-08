#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 145 上定位那个大 torch trace（trace_view.json 或别的名字）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: 145 (只读)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  echo
  echo "== 仓内递归找 trace_view =="
  find /home/qch/tools/remote-env -maxdepth 4 -name 'trace_view*' -printf '%s %TY-%Tm-%Td %p\n' 2>/dev/null

  echo
  echo "== 仓内 145/tmp 子目录 =="
  find /home/qch/tools/remote-env/145/tmp -maxdepth 2 -type f -size +1M -printf '%s %TY-%Tm-%Td %p\n' 2>/dev/null | sort -rn | head -20

  echo
  echo "== /home 下大于 50M 的 json/大文件（maxdepth 6）=="
  find /home -maxdepth 6 -type f \( -name '*.json' -o -name '*.json.gz' -o -name '*.pt.trace*' \) -size +50M \
       -printf '%s %TY-%Tm-%Td %p\n' 2>/dev/null | sort -rn | head -20

  echo
  echo "== 磁盘 =="
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
