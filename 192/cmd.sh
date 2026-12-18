#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。拉 TP2 启动失败的根因（server.log 错误行）+ preflight。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
CUR=$D/vllmBench-tp2/tp2-base_20261218_173351
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：TP2 启动失败根因"

  echo
  echo "===== 1. server.log 大小 ====="
  wc -l "$CUR/logs/server.log"

  echo
  echo "===== 2. server.log 错误/异常行 ====="
  grep -n -iE 'error|traceback|exception|failed|fatal|assert|not supported|no such|missing|cuda|iluvatar|corex|abort|killed|out of memory|invalid' "$CUR/logs/server.log" | head -60

  echo
  echo "===== 3. server.log 前 60 行 ====="
  head -60 "$CUR/logs/server.log"

  echo
  echo "===== 4. server.log 后 120 行 ====="
  tail -120 "$CUR/logs/server.log"

  echo
  echo "===== 5. preflight.log ====="
  cat "$CUR/logs/preflight.log" 2>/dev/null | tail -40

  echo
  echo "===== 6. config.txt / session.json ====="
  cat "$CUR/config.txt" 2>/dev/null
  cat "$CUR/session.json" 2>/dev/null
  cat "$CUR/server.process.json" 2>/dev/null

  echo
  echo "===== 7. 容器里模型路径 ====="
  docker exec corex5-py311 bash -lc "ls -la /home/models/qwen3-8b-w8a8/ | head -12; ls -la /home/models/qwen3-8b-w8a8/model.safetensors"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
