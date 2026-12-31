#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。查 NGC 层下载失败原因：manifest 的层 size 列表、本地已下文件大小、layer19 的 160 字节内容。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

D=/home/qch/ngc_tf/25.02-tf2-py3

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：NGC 层下载失败诊断"
  echo

  echo "===== 1. manifest layers (idx, size, digest, mediaType) ====="
  python3 - "$D/manifest.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
ls=d['layers']
print("n=",len(ls), "total", round(sum(l.get('size',0) for l in ls)/1e9,2),"GB")
for i,l in enumerate(ls):
    print(f"{i:02d} size={l.get('size')} {l.get('digest','')[:24]} {l.get('mediaType','')[:50]}")
PY
  echo

  echo "===== 2. 本地 layers 目录 ====="
  ls -la "$D/layers" 2>/dev/null | head -60
  echo "-- 数量/总大小 --"
  ls "$D/layers" 2>/dev/null | wc -l; du -sh "$D/layers" 2>/dev/null
  echo

  echo "===== 3. layer19 文件内容（160 字节）====="
  f=$(ls "$D/layers"/19_* 2>/dev/null | head -1); echo "file=$f"
  [[ -n "$f" ]] && { ls -la "$f"; head -c 200 "$f" | cat -v; echo; }
  echo

  echo "===== 4. 空文件/小文件 ====="
  find "$D/layers" -type f -size -1k 2>/dev/null | head -20 | while read -r x; do echo "$(stat -c %s "$x") $x"; done
  echo

  echo "===== 5. fetch.log 里 19 号相关 ====="
  grep -n '\[19\]' "$D/fetch.log" 2>/dev/null | head -10

  echo
  echo "### 完成：NGC 层诊断"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
