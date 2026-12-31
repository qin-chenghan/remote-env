#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。MMoE GPU：经代理 curl 拉 NGC arm64 TF 镜像（25.02-tf2-py3）层
#   → 拼 rootfs。9.5GB @ ~1.5MB/s ≈ 1.7h。setsid 后台 + 监控（10 分钟一行，结束即退）。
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
  echo "### 写入：拉 NGC arm64 TF 镜像层 → 拼 rootfs（MMoE GPU 用）"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  df -h / | tail -1
  ls -la "$LOGDIR" 2>/dev/null | head -10 || echo "(无 $LOGDIR)"
  [[ -f "$DONE" ]] && echo "已有 DOWNLOADED $(cat $DONE)"
  echo

  if [[ -f "$DONE" ]]; then
    echo "===== 1. 已下载完 → 直接拼 rootfs ====="
    bash "$DIR/scripts/assemble_ngc_rootfs.sh" 2>&1 | tail -30
    echo "assemble_rc=$?"
  else
    echo "===== 1. setsid 后台下载层（预计 1.7h）====="
    mkdir -p "$LOGDIR"
    rm -f "$LOGDIR/run.pid"
    setsid nohup env TAG="$TAG" bash "$DIR/scripts/fetch_ngc_tf.sh" > "$LOGDIR/fetch.log" 2>&1 < /dev/null &
    echo $! > "$LOGDIR/run.pid"
    disown 2>/dev/null || true
    echo "started pid=$(cat "$LOGDIR/run.pid")"
    sleep 10
    tail -5 "$LOGDIR/fetch.log"
    echo

    echo "===== 2. 监控（10 分钟一行，结束即退）====="
    start=$(date +%s)
    while :; do
      now=$(date +%s); el=$((now - start))
      p=$(pgrep -f 'fetch_ngc_tf' | head -1)
      sz=$(du -sm "$LOGDIR/layers" 2>/dev/null | cut -f1)
      n=$(ls "$LOGDIR/layers" 2>/dev/null | wc -l)
      tail_line=$(tail -2 "$LOGDIR/fetch.log" 2>/dev/null | tr '\n' ' ' | cut -c1-120)
      echo "[$(date -u +%H:%M:%SZ) +${el}s] proc=${p:-no} layers=$n size=${sz:-0}MB | $tail_line"
      [[ -f "$DONE" ]] && { echo "DOWNLOADED $(cat $DONE)"; break; }
      if [[ -z "$p" ]]; then echo "!! 进程不在"; break; fi
      [[ $el -ge $MAX_WAIT ]] && { echo "!! MAX_WAIT=${MAX_WAIT}s"; break; }
      sleep 600
    done
    echo
    echo "===== fetch.log 尾 30 行 ====="
    tail -30 "$LOGDIR/fetch.log" 2>/dev/null
  fi
  echo
  echo "### 完成：NGC TF 镜像拉取"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
