#!/usr/bin/env bash
# 在 165 容器里带 litehost 窗口控制启动 vLLM。
# 需要：LD_PRELOAD 指向昇腾版 liblitehost.so；PYTHONPATH 含 litehost_npu.py 所在目录。
set -uo pipefail

MODEL="${MODEL:-/model/Qwen/Qwen3-32B-W8A8}"
PORT="${PORT:-8848}"
TP="${TP:-4}"
MAX_MODEL_LEN="${MAX_MODEL_LEN:-4096}"
GPU_MEM_UTIL="${GPU_MEM_UTIL:-0.9}"
LOG="${LOG:-/home/qch/vllm_serve.log}"
LH_DIR="${LH_DIR:-/home/qch/tools/remote-env/165/pmu}"

export PYTHONPATH="$LH_DIR${PYTHONPATH:+:$PYTHONPATH}"

exec python3 -m vllm.entrypoints.openai.api_server \
  --host 127.0.0.1 --port "$PORT" \
  --model "$MODEL" --trust_remote_code --dtype auto \
  --max_model_len "$MAX_MODEL_LEN" \
  --distributed_executor_backend mp --pipeline_parallel_size 1 \
  --tensor_parallel_size "$TP" --data_parallel_size 1 \
  --gpu_memory_utilization "$GPU_MEM_UTIL" --kv_cache_dtype auto \
  --enable_chunked_prefill --async-scheduling --no-enable-prefix-caching \
  --worker-cls litehost_npu.LightHostNPUWorker \
  > "$LOG" 2>&1
