#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读监控**（持续到 qwen maxbs 结束）。先打一段诊断（上轮 ulimit 65535 后 bench 仍全失败），
#   然后 exec monitor_qwen_maxbs.sh（30s 一行，结束即退）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 诊断 + 持续监控 Qwen maxbs"
  echo

  echo "===== 0. 诊断：ulimit 65535 后 bench 仍全失败 ====="
  echo "somaxconn=$(cat /proc/sys/net/core/somaxconn 2>/dev/null) tcp_max_syn_backlog=$(cat /proc/sys/net/ipv4/tcp_max_syn_backlog 2>/dev/null)"
  echo "current ulimit -n: $(ulimit -n)"
  echo "-- 当前最新 phase 的 bench.log 尾部 30 行（看错误类型）--"
  latest=$(ls -t /home/qch/qwen_maxbs/logs 2>/dev/null | head -1)
  echo "latest phase dir: $latest"
  tail -30 "/home/qch/qwen_maxbs/logs/$latest/bench.log" 2>/dev/null | grep -vE '^\s*File|^\s*\^' | head -30
  echo "-- server.log 里的请求行（POST /v1/completions / 4xx / 5xx / error）--"
  grep -aE 'POST|HTTP/1.1|error|Error|Exception|Traceback' "/home/qch/qwen_maxbs/logs/$latest/server.log" 2>/dev/null | grep -v 'Route:' | tail -15
  echo "-- 当前进程 --"
  pgrep -af 'qwen_maxbs_128|vllm.entrypoints' | grep -v pgrep | head -4 || echo "(无)"
  echo "-- run.log 尾 10 行 --"
  tail -10 /home/qch/qwen_maxbs/run.log 2>/dev/null
  echo

  echo "===== 1. 持续监控（结束即退）====="
  bash "$DIR/scripts/monitor_qwen_maxbs.sh" 2>&1
  echo "monitor_rc=$?"
  echo
  echo "### 完成：监控"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
