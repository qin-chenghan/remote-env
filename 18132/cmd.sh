#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。set_proxy.sh 的 no_proxy 已修好（proxy_bypass('127.0.0.1')=True 已验证）。
#   上一轮 setsid 重跑的 qwen maxbs 进程还在（server pid 113945，probe 阶段），但它是在旧 no_proxy 下
#   起的——脚本里已 unset proxy，所以无需重启。直接监控到结束。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读监控：等 qwen maxbs 结束（no_proxy 已修）"
  echo

  echo "===== 0. 现状 ====="
  echo "http_proxy=${http_proxy:-<unset>} no_proxy=${no_proxy:-<unset>}"
  pgrep -af 'qwen_maxbs_128|vllm.entrypoints' | grep -v pgrep | head -4 || echo "(无进程)"
  echo "-- run.log 尾 15 行 --"
  tail -15 /home/qch/qwen_maxbs/run.log 2>/dev/null
  echo "-- 最近 phase 目录 --"
  ls -t /home/qch/qwen_maxbs/logs 2>/dev/null | head -3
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
