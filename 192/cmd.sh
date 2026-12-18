#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 模型下载进度（du / 文件大小 / 进程）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### 192 model download status"
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  ls -la /home/models/qwen3-8b-w8a8 2>/dev/null
  echo "--- log ---"
  tail -3 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -3
  echo "--- proc ---"
  pgrep -af dl_w8a8 | grep -v pgrep | head -2 || echo "无下载进程"
  df -h /home | tail -1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
