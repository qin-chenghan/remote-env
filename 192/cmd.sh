#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。挂一个前台等待：每 60s 打进度，下载完成即退出（第一行 DONE 便于识别）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
TOT=9438580672
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 等待 192 模型下载完成（每 60s 打进度，完成退出）"
  echo "开始等待 $(date '+%F %T')  target=$TOT bytes"
  echo "提示: 按 Ctrl-C 可中断等待（下载在后台不受影响）"
  while true; do
    sz=$(stat -c %s "$MODEL/model.safetensors" 2>/dev/null || echo 0)
    busy=$(pgrep -fc 'dl_ms' 2>/dev/null || echo 0)
    pct=$(( sz*100/TOT ))
    printf '%s  size=%s/%s (%s%%)  dl_proc=%s\n' "$(date '+%F %T')" "$sz" "$TOT" "$pct" "$busy"
    if [ "$sz" -ge "$TOT" ] && [ "$busy" = "0" ]; then
      echo "================================================"
      echo "DONE $(date '+%F %T')  size=$sz"
      echo "================================================"
      break
    fi
    if [ "$busy" = "0" ] && [ "$sz" -lt "$TOT" ]; then
      echo "WARN $(date '+%F %T') 下载进程已退出但大小不足 ($sz < $TOT)，请检查 /home/qch/dl_qwen3_8b_w8a8.log"
      tail -5 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -5
      break
    fi
    sleep 60
  done
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
