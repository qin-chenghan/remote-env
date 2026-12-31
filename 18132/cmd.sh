#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。上轮 qwen maxbs 后台进程消失（用户说没进程）：
#   先看 run.log / 进程 / 残留；然后用 setsid 完全脱离会话重跑（nohup 仍可能随 ssh 会话被 kill）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：查上次 qwen maxbs 为何没进程 + setsid 重跑"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  pgrep -af 'qwen_maxbs|vllm.entrypoints' | grep -v pgrep | head -5 || echo "(无相关进程)"
  echo "-- run.pid / done --"
  cat /home/qch/qwen_maxbs/run.pid 2>/dev/null; echo
  ls -la /home/qch/qwen_maxbs/done 2>/dev/null || echo "(无 done)"
  echo "-- run.log 全文 --"
  cat /home/qch/qwen_maxbs/run.log 2>/dev/null | tail -60
  echo "-- logs 目录 --"
  ls -la /home/qch/qwen_maxbs/logs 2>/dev/null
  echo "-- 最近日志文件 --"
  ls -lt /home/qch/qwen_maxbs/logs/*/server.log 2>/dev/null | head -3
  echo "-- 系统日志里有没有被杀 --"
  journalctl --since '-30 min' 2>/dev/null | grep -iE 'oom|killed|qwen_maxbs|vllm' | tail -10 || true
  echo

  echo "===== 1. 清残留 ====="
  for p in $(pgrep -f 'qwen_maxbs_128\.sh|vllm.entrypoints' 2>/dev/null); do echo "kill $p"; kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'qwen_maxbs_128\.sh|vllm.entrypoints' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'qwen_maxbs|vllm.entrypoints' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 2. setsid 完全脱离会话重跑 ====="
  mkdir -p /home/qch/qwen_maxbs
  rm -f /home/qch/qwen_maxbs/done
  # setsid + nohup + stdin</dev/null：不受 ssh 会话退出影响（上次可能被会话清理杀掉）
  setsid nohup env PORT=8848 bash "$DIR/scripts/qwen_maxbs_128.sh" > /home/qch/qwen_maxbs/run.log 2>&1 < /dev/null &
  QPID=$!
  echo $QPID > /home/qch/qwen_maxbs/run.pid
  disown 2>/dev/null || true
  echo "started pid=$QPID"
  sleep 12
  echo "-- 12s 后 --"
  pgrep -af 'qwen_maxbs_128|vllm.entrypoints' | grep -v pgrep | head -4 || echo "(无进程!)"
  tail -8 /home/qch/qwen_maxbs/run.log
  echo
  echo "### 完成：已 setsid 重跑"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
