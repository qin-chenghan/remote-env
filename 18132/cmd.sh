#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。18132 三模型冒烟（环境已离线装完）：
#   Qwen3-0.6B + BERT 用 /home/qch/venv-vllm，din_mmoe 用 /home/qch/venv-tf。
#   只读跑模型，不改环境、不装包。模型在 /home/qch/models。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
MODELS=/home/qch/models

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：三模型冒烟（Qwen3-0.6B / BERT / din_mmoe）"
  echo

  echo "===== 0. 模型与 venv 检查 ====="
  for d in "$MODELS/Qwen3-0.6B" "$MODELS/bert-base-uncased" "$MODELS/din_mmoe/saved_model/1"; do
    echo "$d: $(du -sh "$d" 2>/dev/null | cut -f1) $(ls "$d" 2>/dev/null | head -3 | tr '\n' ' ')"
  done
  echo "venv-vllm: $("$VENV_VLLM/bin/python" -c 'import torch,vllm; print(torch.__version__, "cuda", torch.cuda.is_available(), "vllm", vllm.__version__)' 2>&1 | tail -1)"
  echo "venv-tf  : $("$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -1)"
  nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader 2>&1 | head -2
  echo "-- 共享卡预检 --"
  nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader 2>&1 | head -5 || true
  echo

  echo "===== 1. Qwen3-0.6B 冒烟（venv-vllm, GPU）====="
  timeout 600 env CUDA_VISIBLE_DEVICES=0 "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" qwen 2>&1 | tail -20
  echo "qwen_rc=${PIPESTATUS[0]}"
  echo

  echo "===== 2. BERT 冒烟（venv-vllm, GPU）====="
  timeout 300 env CUDA_VISIBLE_DEVICES=0 "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" bert 2>&1 | tail -15
  echo "bert_rc=${PIPESTATUS[0]}"
  echo

  echo "===== 3. din_mmoe 冒烟（venv-tf, CPU）====="
  timeout 900 "$VENV_TF/bin/python" "$DIR/smoke_models.py" mmoe 2>&1 | tail -20
  echo "mmoe_rc=${PIPESTATUS[0]}"
  echo

  echo "### 完成：三模型冒烟"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
