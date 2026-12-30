#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。查看 venv 安装失败原因（venv_install.log）、din_mmoe 下载结束状态
#   （download.log）、两个 venv 目录内容、模型目录完整性。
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
  echo "### 只读：安装/下载失败原因"
  echo

  echo "===== 1. venv_install.log（尾部 80 行）====="
  ls -la /home/qch/venv_install.log 2>/dev/null
  tail -80 /home/qch/venv_install.log 2>/dev/null || echo "(无)"
  echo

  echo "===== 2. venv 目录 ====="
  for v in /home/qch/venv-vllm /home/qch/venv-tf; do
    echo "-- $v"
    ls -la "$v" 2>/dev/null | head -10
    ls "$v/bin" 2>/dev/null | head -10
  done
  echo

  echo "===== 3. download.log 尾部 40 行 ====="
  tail -40 /home/qch/models/download.log 2>/dev/null || echo "(无)"
  echo "download.done: $(cat /home/qch/models/download.done 2>/dev/null)"
  echo

  echo "===== 4. 模型目录 ====="
  du -sh /home/qch/models/* 2>/dev/null
  echo "-- din_mmoe --"
  ls -la /home/qch/models/din_mmoe 2>/dev/null | head -15
  ls -la /home/qch/models/din_mmoe/saved_model/1 2>/dev/null | head -8
  ls -la /home/qch/models/din_mmoe/parts 2>/dev/null | head -5
  echo "-- saved_model.tar.gz 是否存在 --"
  ls -la /home/qch/models/din_mmoe/saved_model.tar.gz 2>/dev/null || echo "(无)"
  echo "-- Qwen / bert 关键文件 --"
  ls -la /home/qch/models/Qwen3-0.6B/model.safetensors /home/qch/models/bert-base-uncased/model.safetensors 2>/dev/null
  echo

  echo "### 完成：失败原因查看"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
