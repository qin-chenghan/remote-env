#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。Qwen bench 全失败：server 在请求进来时连接 reset / refused。
#   查 probe server.log 全文（启动→shutdown 之间）、dmesg OOM、内存、iter1 server.log 头尾。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：server 崩溃原因"
  echo

  echo "===== 1. probe server.log 行数/全部（过滤掉超长 config 行）====="
  wc -l /home/qch/qwen_maxbs/logs/probe/server.log 2>/dev/null
  grep -vE 'non-default args|Initializing a V1 LLM engine' /home/qch/qwen_maxbs/logs/probe/server.log 2>/dev/null | tail -120
  echo

  echo "===== 2. iter1 server.log 过滤后（尾 80 行）====="
  grep -vE 'non-default args|Initializing a V1 LLM engine' /home/qch/qwen_maxbs/logs/iter1/server.log 2>/dev/null | tail -80
  echo

  echo "===== 3. dmesg（OOM / kill / cuda）====="
  dmesg 2>/dev/null | grep -iE 'oom|killed process|out of memory|cuda|xid|nvrm' | tail -20 || echo "(无权限或无)"
  echo "-- 内存 --"
  free -g | head -3
  echo "-- nvidia-smi 当前 --"
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader
  echo

  echo "===== 4. bench.log 头部 60 行（看 bench 是怎么报错的）====="
  head -60 /home/qch/qwen_maxbs/logs/probe/bench.log 2>/dev/null
  echo

  echo "===== 5. 端口/进程状态 ====="
  pgrep -af 'vllm|api_server' | grep -v pgrep | head -5 || echo "(无)"
  (command -v ss >/dev/null && ss -ltnp 2>/dev/null | grep -E '8848') || true

  echo
  echo "### 完成：崩溃原因排查"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
