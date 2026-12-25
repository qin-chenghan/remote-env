#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 235 8B 模型分块下载进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DST=/home/models/qwen3-8b-w8a8

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 8B 下载进度"
  echo
  echo "-- 进程 --"
  pgrep -af 'dl_8b_chunks|curl.*model.safetensors' | head -8 || echo "无下载进程"
  echo "-- dl_chunks.log --"
  tail -15 "$DST/dl_chunks.log" 2>/dev/null
  echo "-- parts --"
  ls -la "$DST/parts" 2>/dev/null | head -25
  echo "-- 已下载大小 --"
  du -sh "$DST/parts" "$DST" 2>/dev/null
  ls -l "$DST/model.safetensors" 2>/dev/null || echo "model.safetensors 尚未生成"
  echo "-- dl.log 尾 --"
  tail -3 "$DST/dl.log" 2>/dev/null
  echo "### 完成"
} 2>&1 | tee "$OUT"
