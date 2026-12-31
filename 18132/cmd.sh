#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。Qwen maxbs 重跑：根因 ulimit -n（2500 并发连 server 全 reset，
#   warmup 16 条却成功）→ 脚本已加 `ulimit -n 65535`；后台重跑，日志 /home/qch/qwen_maxbs/run.log
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：Qwen maxbs 重跑（修 ulimit -n）"
  echo

  echo "===== 0. 前置 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  echo "current ulimit -n: $(ulimit -n) (hard: $(ulimit -Hn))"
  echo "sysctl fs.file-max: $(cat /proc/sys/fs/file-max 2>/dev/null)"
  pgrep -af 'vllm.entrypoints' | grep -v pgrep | head -3 || echo "(无残留 server)"
  echo

  echo "===== 1. 清残留 ====="
  for p in $(pgrep -f 'vllm.entrypoints.openai.api_server|vllm.entrypoints.cli.main' 2>/dev/null); do echo "kill $p"; kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 2. 后台重跑 qwen maxbs（ulimit 65535）====="
  mkdir -p /home/qch/qwen_maxbs
  rm -f /home/qch/qwen_maxbs/done /home/qch/qwen_maxbs/run.pid
  nohup env PORT=8848 bash "$DIR/scripts/qwen_maxbs_128.sh" > /home/qch/qwen_maxbs/run.log 2>&1 &
  echo $! > /home/qch/qwen_maxbs/run.pid
  echo "started pid=$(cat /home/qch/qwen_maxbs/run.pid)"
  sleep 10
  kill -0 "$(cat /home/qch/qwen_maxbs/run.pid)" 2>/dev/null && echo "still running" || echo "exited early"
  tail -5 /home/qch/qwen_maxbs/run.log
  echo
  echo "### 完成：重跑已启动；再跑本脚本或 scripts/monitor_qwen_maxbs.sh 监控"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
