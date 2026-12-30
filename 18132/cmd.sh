#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。为最大 bs 数学预估采样 L20 硬件参数 + 查 TF 能不能看见 GPU +
#   复测 Qwen3-0.6B vLLM 的 KV 池容量（gpu_memory_utilization=0.9）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：L20 参数 / TF GPU 可见性 / Qwen KV 池(0.9)"
  echo

  echo "===== 1. L20 硬件参数 ====="
  nvidia-smi --query-gpu=name,memory.total,memory.free,power.limit,power.max_limit,clocks.max.sm,clocks.max.mem,clocks.current.sm,clocks.current.mem --format=csv 2>&1
  nvidia-smi -q 2>/dev/null | grep -iE 'Product Architecture|Bus Width|Memory Bus Width|Total|Max Clocks|SM|Memory|ECC' | head -25
  echo "-- device attr（torch）--"
  "$VENV_VLLM/bin/python" - <<'PY' 2>&1 | tail -25
import torch
p = torch.cuda.get_device_properties(0)
print("name", p.name, "total_memory_GiB", round(p.total_memory/2**30,2))
print("multi_processor_count", p.multi_processor_count, "major_minor", p.major, p.minor)
for attr in ["shared_memory_per_block", "shared_memory_per_multiprocessor", "regs_per_multiprocessor", "L2_cache_size", "max_threads_per_multi_processor"]:
    print(attr, getattr(p, attr, "n/a"))
PY
  echo

  echo "===== 2. TF 能否看见 GPU ====="
  "$VENV_TF/bin/python" - <<'PY' 2>&1 | grep -iE 'tensorflow|GPU|device|XLA' | head -15
import tensorflow as tf
print("tensorflow", tf.__version__)
print("built with cuda:", tf.test.is_built_with_cuda())
print("gpus:", tf.config.list_physical_devices('GPU'))
PY
  echo "-- TF wheel 是否 CPU-only: 看所装包 --"
  "$VENV_TF/bin/pip" list 2>/dev/null | grep -iE '^(tensorflow)' | head -5
  echo

  echo "===== 3. Qwen3-0.6B KV 池 @ util 0.9（用 vllm 的显存探测）====="
  cd /home/qch
  timeout 600 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT \
    CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp VLLM_USE_FLASHINFER_SAMPLER=0 \
    "$VENV_VLLM/bin/python" - <<'PY' 2>&1 | grep -iE 'KV cache|Available|Maximum concurrency|gpu_memory|memory' | head -15
from vllm import LLM
llm = LLM(model="/home/qch/models/Qwen3-0.6B", max_model_len=4096, gpu_memory_utilization=0.9, enforce_eager=True)
print("LLM init ok")
PY
  echo

  echo "===== 4. 32 上 MMoE GPU 路径的参照（脚本归档）====="
  ls /home/qch/tools/remote-env 2>/dev/null | head -3 || true
  echo "(参考：32 的 run_gpu.sh 使用 tensorflow 2.16.2 corex 镜像)"

  echo
  echo "### 完成：L20 参数采样"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
