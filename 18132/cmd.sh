#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。Qwen 冒烟新根因：
#   vLLM 0.23 默认 FlashInfer 采样，首次 JIT 编译要 nvcc，机器无 CUDA toolkit（无 /usr/local/cuda）。
#   → 用 VLLM_USE_FLASHINFER_SAMPLER=0 关掉 FlashInfer 采样（改原生 torch 采样），重跑 Qwen 冒烟。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
OUTLOG=/home/qch/qwen_smoke_full.log

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：关 FlashInfer 采样器，重跑 Qwen 冒烟"
  echo

  echo "===== 0. CUDA toolkit / nvcc 现状 ====="
  command -v nvcc || echo "nvcc 不在 PATH"
  ls -d /usr/local/cuda* /usr/local/cuda/bin/nvcc 2>&1 | head -5
  echo "-- 检查 vllm envs 里的开关默认值 --"
  grep -n 'VLLM_USE_FLASHINFER_SAMPLER' "$VENV_VLLM/lib64/python3.11/site-packages/vllm/envs.py" 2>/dev/null | head -5
  echo

  echo "===== 1. 重跑 Qwen3-0.6B 冒烟（VLLM_USE_FLASHINFER_SAMPLER=0）====="
  mkdir -p /home/qch/tmp
  cd /home/qch
  timeout 900 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT \
    CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp \
    VLLM_USE_FLASHINFER_SAMPLER=0 \
    "$VENV_VLLM/bin/python" "$DIR/smoke_models.py" qwen > "$OUTLOG" 2>&1
  echo "qwen_rc=$?"
  echo "-- 输出尾部 40 行 --"
  tail -40 "$OUTLOG"
  echo
  echo "-- 错误行 --"
  grep -n -iE 'error|Traceback|RuntimeError|Exception|OUT:' "$OUTLOG" | tail -15
  echo
  echo "### 完成：关 FlashInfer 采样器后的 Qwen 冒烟"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
