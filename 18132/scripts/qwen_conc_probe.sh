#!/usr/bin/env bash
# 18132: Qwen 并发阶梯探测——找"从第几个并发开始 bench 全失败"的阈值，并采集 server 进程 limits / 内核 TCP 参数。
#   复用 qwen_maxbs 的启动方式（VLLM_USE_FLASHINFER_SAMPLER=0, ulimit 65535）。
#   输出：/home/qch/qwen_conc_probe/ 下 logs/
set -uo pipefail
ulimit -n 65535 2>/dev/null || true

VENV=/home/qch/venv-vllm
PY="$VENV/bin/python"
MODEL=/home/qch/models/Qwen3-0.6B
OUTDIR=/home/qch/qwen_conc_probe
PORT=8848
mkdir -p "$OUTDIR/logs" /home/qch/tmp

echo "### conc probe start $(date -u +%FT%TZ) ulimit=$(ulimit -n)"
echo "### kernel: tcp_abort_on_overflow=$(cat /proc/sys/net/ipv4/tcp_abort_on_overflow 2>/dev/null) somaxconn=$(cat /proc/sys/net/core/somaxconn) syn_backlog=$(cat /proc/sys/net/ipv4/tcp_max_syn_backlog) port_range=$(cat /proc/sys/net/ipv4/ip_local_port_range | tr '\t' '-')"
echo "### conntrack: max=$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null || echo n/a) count=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null || echo n/a)"

CLEAN=(env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD -u LD_AUDIT -u LD_DEBUG -u LD_DEBUG_OUTPUT
       -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY
       -u no_proxy -u NO_PROXY
       -u LD_BIND_NOT -u LD_PROFILE -u VLLM_TORCH_PROFILER_DIR -u PROFILER_CONFIG -u TORCH_PROFILER_DIR
       CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp VLLM_USE_FLASHINFER_SAMPLER=0)

echo "===== start server (max_num_seqs=2500, max_num_batched_tokens=2500) ====="
"${CLEAN[@]}" "$PY" -m vllm.entrypoints.openai.api_server \
    --host 127.0.0.1 --port $PORT --model "$MODEL" --trust-remote-code --dtype auto \
    --max-model-len 4096 --max-num-seqs 2500 --max-num-batched-tokens 2500 \
    --gpu-memory-utilization 0.9 --kv-cache-dtype auto --enable-chunked-prefill \
    --compilation-config '{"cudagraph_mode":"FULL_DECODE_ONLY","mode":0}' \
    --async-scheduling --no-enable-prefix-caching --tensor-parallel-size 1 \
    > "$OUTDIR/logs/server.log" 2>&1 &
SPID=$!
ok=0
for _ in $(seq 1 120); do
  kill -0 $SPID 2>/dev/null || { echo "!! server exited"; tail -20 "$OUTDIR/logs/server.log"; exit 20; }
  curl -sf --noproxy '*' --max-time 3 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && { ok=1; break; }
  sleep 3
done
[[ $ok -eq 1 ]] || { echo "!! health timeout"; tail -30 "$OUTDIR/logs/server.log"; kill $SPID; exit 21; }
echo "server healthy pid=$SPID"
echo "-- server process limits --"
grep -E 'open files|processes' /proc/$SPID/limits 2>/dev/null
echo "-- 监听 socket --"
(ss -ltnp 2>/dev/null | grep ":$PORT") || true
echo "-- server.log KV --"
grep -m2 -E 'GPU KV cache size|Maximum concurrency' "$OUTDIR/logs/server.log"

for C in 16 50 100 200 400 600 800 1000 1200 1325 1500 2000 2500; do
  echo
  echo "===== conc=$C ====="
  timeout 300 "${CLEAN[@]}" "$PY" -m vllm.entrypoints.cli.main bench serve \
      --backend vllm --num_prompts $C --num-warmups 4 --max-concurrency $C \
      --dataset_name random --random_input_len 128 --random_output_len 128 \
      --host 127.0.0.1 --port $PORT --model "$MODEL" --trust-remote-code \
      --ignore_eos --top_p 1 --top_k -1 --temperature 0 --seed 42 \
      > "$OUTDIR/logs/bench_c$C.log" 2>&1
  rc=$?
  echo "bench_rc=$rc"
  grep -E 'Successful requests|Failed requests|Benchmark duration|Output token throughput|Median TTFT|Median TPOT' "$OUTDIR/logs/bench_c$C.log" | head -8
  kill -0 $SPID 2>/dev/null && echo "server alive" || { echo "!! server DEAD"; break; }
done

echo
echo "===== server.log 尾 40 行（过滤 config 行）====="
grep -vE 'non-default args|Initializing a V1 LLM engine' "$OUTDIR/logs/server.log" | tail -40
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
echo "### conc probe done $(date -u +%FT%TZ)"
