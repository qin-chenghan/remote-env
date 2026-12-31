#!/usr/bin/env bash
# 18132: Qwen 请求层诊断——起 server 后：
#   1) curl POST /v1/completions（非流式 + 流式）
#   2) bench serve 无 warmup（conc=4）
#   3) bench serve 有 warmup（conc=4）
#   4) 打印 bench 报错细节
set -uo pipefail
ulimit -n 65535 2>/dev/null || true

VENV=/home/qch/venv-vllm
PY="$VENV/bin/python"
MODEL=/home/qch/models/Qwen3-0.6B
OUTDIR=/home/qch/qwen_http_probe
PORT=8848
mkdir -p "$OUTDIR" /home/qch/tmp

CLEAN=(env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD -u LD_AUDIT -u LD_DEBUG -u LD_DEBUG_OUTPUT
       -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY
       -u no_proxy -u NO_PROXY
       -u LD_BIND_NOT -u LD_PROFILE -u VLLM_TORCH_PROFILER_DIR -u PROFILER_CONFIG -u TORCH_PROFILER_DIR
       CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp VLLM_USE_FLASHINFER_SAMPLER=0)

echo "### http probe $(date -u +%FT%TZ)"
echo "-- 清理残留 --"
for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs|qwen_conc' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
sleep 2
for p in $(pgrep -f 'vllm.entrypoints' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done

echo "===== start server (max_num_seqs=1325) ====="
"${CLEAN[@]}" "$PY" -m vllm.entrypoints.openai.api_server \
    --host 127.0.0.1 --port $PORT --model "$MODEL" --trust-remote-code --dtype auto \
    --max-model-len 4096 --max-num-seqs 1325 \
    --gpu-memory-utilization 0.9 --kv-cache-dtype auto --enable-chunked-prefill \
    --compilation-config '{"cudagraph_mode":"FULL_DECODE_ONLY","mode":0}' \
    --async-scheduling --no-enable-prefix-caching --tensor-parallel-size 1 \
    > "$OUTDIR/server.log" 2>&1 &
SPID=$!
ok=0
for _ in $(seq 1 120); do
  kill -0 $SPID 2>/dev/null || { echo "!! server exited"; tail -20 "$OUTDIR/server.log"; exit 20; }
  curl -sf --noproxy '*' --max-time 3 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && { ok=1; break; }
  sleep 3
done
[[ $ok -eq 1 ]] || { echo "!! health timeout"; exit 21; }
echo "server healthy pid=$SPID"

echo
echo "===== 1. curl /v1/completions（非流式）====="
curl -s --noproxy '*' --max-time 60 -X POST "http://127.0.0.1:$PORT/v1/completions" \
  -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"prompt\":\"The capital of France is\",\"max_tokens\":16,\"temperature\":0}" \
  -w '\nHTTP %{http_code} time=%{time_total}\n' 2>&1 | tail -6

echo
echo "===== 2. curl /v1/completions（流式）====="
curl -s --noproxy '*' --max-time 60 -N -X POST "http://127.0.0.1:$PORT/v1/completions" \
  -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"prompt\":\"The capital of France is\",\"max_tokens\":8,\"temperature\":0,\"stream\":true}" \
  -w '\nHTTP %{http_code} time=%{time_total}\n' 2>&1 | tail -8

echo
echo "===== 3. bench serve 无 warmup conc=4 ====="
timeout 300 "${CLEAN[@]}" "$PY" -m vllm.entrypoints.cli.main bench serve \
    --backend vllm --num_prompts 4 --num-warmups 0 --max-concurrency 4 \
    --dataset_name random --random_input_len 128 --random_output_len 128 \
    --host 127.0.0.1 --port $PORT --model "$MODEL" --trust-remote-code \
    --ignore_eos --top_p 1 --top_k -1 --temperature 0 --seed 42 \
    > "$OUTDIR/bench_nowarm.log" 2>&1
echo "rc=$?"
grep -E 'Successful|Failed|Warmup|Error|Traceback|reset|refused' "$OUTDIR/bench_nowarm.log" | head -10

echo
echo "===== 4. bench serve 有 warmup conc=4 ====="
timeout 300 "${CLEAN[@]}" "$PY" -m vllm.entrypoints.cli.main bench serve \
    --backend vllm --num_prompts 4 --num-warmups 4 --max-concurrency 4 \
    --dataset_name random --random_input_len 128 --random_output_len 128 \
    --host 127.0.0.1 --port $PORT --model "$MODEL" --trust-remote-code \
    --ignore_eos --top_p 1 --top_k -1 --temperature 0 --seed 42 \
    > "$OUTDIR/bench_warm.log" 2>&1
echo "rc=$?"
grep -E 'Successful|Failed|Warmup|Error|Traceback|reset|refused' "$OUTDIR/bench_warm.log" | head -10

echo
echo "===== 5. bench 错误细节（bench_warm.log 尾部 60 行）====="
tail -60 "$OUTDIR/bench_warm.log" | grep -vE '^\s*File|^\s*\^'

echo
echo "===== 6. server.log 中 POST 请求记录 ====="
grep -E 'POST|HTTP/1.1' "$OUTDIR/server.log" | tail -15

echo
echo "===== 7. 环境变量（代理相关）====="
echo "http_proxy=${http_proxy:-<unset>} https_proxy=${https_proxy:-<unset>} no_proxy=${no_proxy:-<unset>}"
echo "HTTP_PROXY=${HTTP_PROXY:-<unset>} HTTPS_PROXY=${HTTPS_PROXY:-<unset>} NO_PROXY=${NO_PROXY:-<unset>}"

kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
echo "### http probe done $(date -u +%FT%TZ)"
