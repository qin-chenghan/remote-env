#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。NGC 层下载续跑：根因=token 过期（19 层起 160B UNAUTHORIZED json）。
#   fetch_ngc_tf.sh 已改成每层前刷新 token + 401 重试；已下好的 18 层（5.6GB）缓存复用，只下剩余。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TAG=25.02-tf2-py3
LOGDIR=/home/qch/ngc_tf/$TAG
DONE=$LOGDIR/DOWNLOADED
MAX_WAIT="${MAX_WAIT:-10800}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：NGC 层下载续跑（每层刷新 token）"
  echo

  echo "===== 0. 现状 ====="
  ls "$LOGDIR/layers" 2>/dev/null | wc -l
  du -sh "$LOGDIR/layers" 2>/dev/null
  ls -la "$LOGDIR/layers"/*.tar.gz 2>/dev/null | awk '$5<4096{print $5, $9}' | head -10
  echo "-- 清掉 160B 坏文件 --"
  for f in $(find "$LOGDIR/layers" -name '*.tar.gz' -size -4k 2>/dev/null); do
    sz=$(stat -c %s "$f"); echo "rm $sz $f"; rm -f "$f"
  done
  echo "-- 剩余层数（按 size 校验）--"
  python3 - "$LOGDIR" <<'PY'
import json,os,sys
d=json.load(open(os.path.join(sys.argv[1],'manifest.json')))
lay=os.path.join(sys.argv[1],'layers')
miss=0
for i,l in enumerate(d['layers']):
    f=os.path.join(lay, f"{i:02d}_{l['digest'].split(':')[1][:16]}.tar.gz")
    if not (os.path.exists(f) and os.path.getsize(f)==l['size']): miss+=1
print("missing:", miss, "of", len(d['layers']))
PY
  echo

  if [[ -f "$DONE" ]]; then
    echo "已 DOWNLOADED"
  else
    echo "===== 1. setsid 后台续跑 ====="
    rm -f "$LOGDIR/run.pid"
    setsid nohup env TAG="$TAG" bash "$DIR/scripts/fetch_ngc_tf.sh" > "$LOGDIR/fetch2.log" 2>&1 < /dev/null &
    echo $! > "$LOGDIR/run.pid"
    disown 2>/dev/null || true
    echo "started pid=$(cat $LOGDIR/run.pid)"
    sleep 10
    tail -5 "$LOGDIR/fetch2.log"
    echo
    echo "===== 2. 监控（10 分钟一行，结束即退）====="
    start=$(date +%s)
    while :; do
      now=$(date +%s); el=$((now - start))
      p=$(pgrep -f 'fetch_ngc_tf' | head -1)
      sz=$(du -sm "$LOGDIR/layers" 2>/dev/null | cut -f1)
      tail_line=$(tail -2 "$LOGDIR/fetch2.log" 2>/dev/null | tr '\n' ' ' | cut -c1-120)
      echo "[$(date -u +%H:%M:%SZ) +${el}s] proc=${p:-no} size=${sz:-0}MB | $tail_line"
      [[ -f "$DONE" ]] && { echo "DOWNLOADED $(cat $DONE)"; break; }
      if [[ -z "$p" ]]; then echo "!! 进程不在"; break; fi
      [[ $el -ge $MAX_WAIT ]] && { echo "!! MAX_WAIT"; break; }
      sleep 600
    done
    echo "-- fetch2.log 尾 30 行 --"
    tail -30 "$LOGDIR/fetch2.log" 2>/dev/null
  fi
  echo
  echo "### 完成：NGC 层续跑"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
