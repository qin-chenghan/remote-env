#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。测 184 下载速度 + 看 184/192 两边进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：184 下载速度 + 两边进度"

  echo
  echo "===== 1. 184 当前进度 + 实测速度（10s 内两次 stat） ====="
  s1=$(stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null || echo 0)
  sleep 10
  s2=$(stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null || echo 0)
  echo "s1=$s1 s2=$s2 delta=$((s2-s1)) bytes in 10s => $(( (s2-s1)/10/1024 )) KB/s"
  echo "--- watch log tail ---"
  tail -4 /home/qch/dl_qwen3_8b_w8a8.watch.log 2>/dev/null
  echo "--- dl log tail ---"
  tail -2 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -2
  echo "--- proc ---"
  pgrep -af dl_ms_184 | grep -v pgrep | head -2 || echo "184 下载进程已结束"

  echo
  echo "===== 2. 192 当前进度（只读 ssh） ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new root@141.61.11.192 'stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null; tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr "\r" "\n" | tail -1' 2>&1 | tail -3
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
