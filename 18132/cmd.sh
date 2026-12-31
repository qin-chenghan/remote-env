#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。Qwen bench 即使 conc=16 也全失败，curl /health 却 200：
#   做 HTTP 层诊断——curl 直接打 /v1/completions（非流式/流式）、bench 无 warmup vs 有 warmup、
#   看 bench 报错细节与 server.log 的 POST 记录、代理环境变量。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：Qwen HTTP 层诊断"
  echo
  timeout 1200 bash "$DIR/scripts/qwen_http_probe.sh" 2>&1
  echo "http_probe_rc=$?"
  echo
  echo "### 完成：HTTP 层诊断"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
