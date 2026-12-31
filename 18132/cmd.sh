#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。Qwen bench 全失败（ulimit 65535 后仍失败，server.log 无 POST 记录）：
#   跑并发阶梯探测（16 → 2500），找阈值 + 采 server limits / 内核 TCP 参数。同步跑（预计几分钟）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：Qwen 并发阶梯探测"
  echo

  echo "===== 0. 前置 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  pgrep -af 'vllm.entrypoints|qwen_maxbs' | grep -v pgrep | head -4 || echo "(无残留)"
  echo "-- 清理残留 --"
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs_128' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs_128' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints|qwen_maxbs' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 1. 并发阶梯探测 ====="
  timeout 2400 bash "$DIR/scripts/qwen_conc_probe.sh" 2>&1
  echo "probe_rc=$?"
  echo
  echo "### 完成：并发阶梯探测"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
