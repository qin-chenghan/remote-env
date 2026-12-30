#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读调试**。18132 Qwen3-0.6B vLLM 冒烟失败（Engine core initialization failed）：
#   用更 verbose 的方式重跑一次，抓完整 root cause（不 tail 截断），加设备/驱动/env 体检。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
MODELS=/home/qch/models

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 调试：vLLM EngineCore 初始化失败"
  echo

  echo "===== 0. GPU / 驱动 / 设备节点 ====="
  nvidia-smi 2>&1 | head -18
  ls -la /dev/nvidia* 2>&1 | head -8
  echo "-- driver / cuda 版本 --"
  nvidia-smi --query-gpu=driver_version --format=csv,noheader
  "$VENV_VLLM/bin/python" - <<'PY'
import torch
print("torch", torch.__version__)
print("cuda_available", torch.cuda.is_available())
if torch.cuda.is_available():
    print("device0", torch.cuda.get_device_name(0), "cc", torch.cuda.get_device_capability(0))
    x = torch.randn(64,64,device="cuda")
    print("matmul ok", float((x@x).sum()))
PY
  echo

  echo "===== 1. 环境变量/污染体检 ====="
  env | grep -iE 'VLLM|CUDA|TORCH|NCCL|LD_PRELOAD|LD_AUDIT' | head -20 || echo "(无相关 env)"
  echo "-- ldd vllm 扩展 --"
  "$VENV_VLLM/bin/python" -c 'import vllm, os; print(vllm.__file__)' 2>&1 | tail -1
  echo

  echo "===== 2. 极小例子复现（vllm 0.23 新版 API）====="
  cd /tmp
  timeout 600 env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT -u VLLM_WORKER_MULTIPROC_METHOD \
    CUDA_VISIBLE_DEVICES=0 \
    "$VENV_VLLM/bin/python" - <<'PY' > /tmp/vllm_smoke_debug.txt 2>&1
import os, traceback
os.environ["VLLM_LOGGING_LEVEL"] = "DEBUG"
print("VLLM env:", {k:v for k,v in os.environ.items() if "VLLM" in k or "CUDA" in k})
try:
    from vllm import LLM, SamplingParams
    print("imported vllm")
    llm = LLM(model="/home/qch/models/Qwen3-0.6B", max_model_len=2048,
              gpu_memory_utilization=0.5, enforce_eager=True)
    out = llm.generate(["The capital of France is"], SamplingParams(max_tokens=16, temperature=0))
    print("GEN OUT:", repr(out[0].outputs[0].text))
except Exception:
    traceback.print_exc()
PY
  echo "smoke rc=$?"
  echo "-- debug 输出（前 150 行）--"
  head -150 /tmp/vllm_smoke_debug.txt
  echo "..."
  echo "-- debug 输出（尾部 80 行）--"
  tail -80 /tmp/vllm_smoke_debug.txt
  echo

  echo "===== 3. vllm 环境检查 ====="
  "$VENV_VLLM/bin/python" -m vllm.collect_env 2>&1 | tail -30 || true

  echo
  echo "### 完成：vLLM 调试"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
