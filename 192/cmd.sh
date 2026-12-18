#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。挂起等待分段下载完成（每 60s 打进度，完成打印 DONE 退出）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
PARTS=$MODEL/parts
TOT=9438580672
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 等待分段下载完成（每 60s 进度）"
  while true; do
    done_bytes=$(du -sb "$PARTS" 2>/dev/null | awk '{print $1}')
    done_bytes=${done_bytes:-0}
    parts_done=$(ls "$PARTS"/part_[0-9][0-9] 2>/dev/null | wc -l | tr -d ' ')
    proc=$(pgrep -fc 'dl_chunks' 2>/dev/null || echo 0)
    msz=$(stat -c %s "$MODEL/model.safetensors" 2>/dev/null || echo 0)
    printf '%s  parts=%s/19  bytes=%s/%s (%s%%)  merged=%s  proc=%s\n' \
      "$(date '+%F %T')" "$parts_done" "$done_bytes" "$TOT" "$((done_bytes*100/TOT))" "$msz" "$proc"
    if [ "$msz" -ge "$TOT" ]; then
      echo "================================================"
      echo "DONE $(date '+%F %T')  merged size=$msz"
      echo "================================================"
      tail -5 /home/qch/dl_chunks.log 2>/dev/null
      break
    fi
    if [ "$proc" = "0" ] && [ "$parts_done" -lt 19 ] && [ "$msz" -lt "$TOT" ]; then
      echo "WARN $(date '+%F %T') dl_chunks 进程已退出但未完成 (parts=$parts_done merged=$msz)"
      tail -15 /home/qch/dl_chunks.log 2>/dev/null
      break
    fi
    sleep 60
  done
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
