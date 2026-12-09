#!/usr/bin/env bash
# 在 165 的 v0.23.0 容器里启动 vLLM 服务，参数尽量对齐 32 的基线（见 analysis/mock/负载分析/）。
# 差异：量化由 compressed-tensors 换成 modelslim（vLLM-ascend 自动识别）；worker 用默认；
#       去掉天数特有的 host 优化环境变量。
set -uo pipefail

MODEL="${MODEL:-/model/Qwen/Qwen3-32B-W8A8}"
PORT="${PORT:-8848}"
TP="${TP:-4}"
MAX_MODEL_LEN="${MAX_MODEL_LEN:-4096}"
GPU_MEM_UTIL="${GPU_MEM_UTIL:-0.9}"
LOG="${LOG:-/home/qch/vllm_serve.log}"

exec python3 -m vllm.entrypoints.openai.api_server \
  --host 127.0.0.1 --port "$PORT" \
  --model "$MODEL" --trust_remote_code --dtype auto \
  --max_model_len "$MAX_MODEL_LEN" \
  --distributed_executor_backend mp --pipeline_parallel_size 1 \
  --tensor_parallel_size "$TP" --data_parallel_size 1 \
  --gpu_memory_utilization "$GPU_MEM_UTIL" --kv_cache_dtype auto \
  --enable_chunked_prefill --async-scheduling --no-enable-prefix-caching \
  > "$LOG" 2>&1
