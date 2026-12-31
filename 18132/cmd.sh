#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。no_proxy 已修好（proxy_bypass('127.0.0.1')=True）。
#   清掉残留（上一轮 conc probe 的 server pid 113945），setsid 重跑 qwen maxbs，
#   然后持续监控到结束（30s 一行，结束即退）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：清残留 + 重跑 qwen maxbs（no_proxy 已修）+ 持续监控"
  echo

  echo "===== 0. 现状 ====="
  echo "http_proxy=${http_proxy:-<unset>} no_proxy=${no_proxy:-<unset>}"
  pgrep -af 'qwen_maxbs_128|qwen_conc_probe|vllm.entrypoints' | grep -v pgrep | head -6 || echo "(无进程)"
  echo

  echo "===== 1. 清残留 ====="
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs_128|qwen_conc_probe' 2>/dev/null); do echo "kill $p"; kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs_128|qwen_conc_probe' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints|qwen_maxbs' | grep -v pgrep | head -2 || echo 无)"
  sleep 2
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader
  echo

  echo "===== 2. setsid 重跑 qwen maxbs ====="
  mkdir -p /home/qch/qwen_maxbs
  rm -f /home/qch/qwen_maxbs/done
  setsid nohup env PORT=8848 bash "$DIR/scripts/qwen_maxbs_128.sh" > /home/qch/qwen_maxbs/run.log 2>&1 < /dev/null &
  echo $! > /home/qch/qwen_maxbs/run.pid
  disown 2>/dev/null || true
  echo "started pid=$(cat /home/qch/qwen_maxbs/run.pid)"
  sleep 8
  tail -3 /home/qch/qwen_maxbs/run.log
  echo

  echo "===== 3. 持续监控（结束即退）====="
  bash "$DIR/scripts/monitor_qwen_maxbs.sh" 2>&1
  echo "monitor_rc=$?"
  echo

  echo "### 完成：重跑 + 监控"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
