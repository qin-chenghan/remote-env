#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。
#   1) 只读监控 Qwen maxbs（EngineCore 在跑）直到结束——scripts/monitor_qwen_maxbs.sh
#   2) 清理纯 CPU TF（venv-tf / venv-tf-gpu / wheels-tf-gpu / wheelhouse-tf）——scripts/cleanup_cpu_tf.sh
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：监控 Qwen maxbs + 清理纯 CPU TF"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader | head -2
  pgrep -af 'vllm|qwen_maxbs' | grep -v pgrep | head -6 || echo "(无 qwen 进程)"
  echo "-- /home/qch 占用 --"
  du -sh /home/qch/* 2>/dev/null | sort -rh | head -12
  echo

  echo "===== 1. 清理纯 CPU TF（/home/qch 下）====="
  bash "$DIR/scripts/cleanup_cpu_tf.sh" 2>&1
  echo "cleanup_rc=$?"
  echo

  echo "===== 2. 监控 Qwen maxbs 到结束（30s 一行）====="
  bash "$DIR/scripts/monitor_qwen_maxbs.sh" 2>&1
  echo "monitor_rc=$?"
  echo

  echo "### 完成：清理 + Qwen maxbs 监控"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
