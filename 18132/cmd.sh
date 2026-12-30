#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读/本地运行**。抓 Qwen 冒烟失败的完整输出（不 tail 截断），看
#   EngineCore 真正的 root cause（可能已经是新错误了，Python.h 已 ok）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
RUNLOG=/home/qch/qwen_smoke_full.log

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 抓 Qwen 冒烟完整输出"
  echo

  mkdir -p /home/qch/tmp
  cd /home/qch
  timeout 900 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT \
    CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp \
    VLLM_LOGGING_LEVEL=INFO \
    "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" qwen > "$RUNLOG" 2>&1
  echo "qwen_rc=$?"
  echo "log_lines=$(wc -l < "$RUNLOG")"
  echo

  echo "===== 1. 错误相关行（grep）====="
  grep -n -iE 'error|Error|Exception|fatal|Traceback|failed|RuntimeError|assert|CUDA|compil' "$RUNLOG" | head -60
  echo

  echo "===== 2. 完整输出 前 120 行 ====="
  head -120 "$RUNLOG"
  echo
  echo "===== 3. 完整输出 尾部 120 行 ====="
  tail -120 "$RUNLOG"
  echo

  echo "### 完成：Qwen 冒烟完整输出"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
