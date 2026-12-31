#!/usr/bin/env bash
# 18132: 用已知最大 bs 测「最大吞吐」——对每个 case（128/128、1024/1024）在 max_num_seqs=MAXBS 下
#   扫并发档位（concurrency），每个档起一次 server + bench serve，记录 out/total tok/s、TTFT、TPOT、
#   max_running/waiting/KV/preempt。
#   口径同 maxbs 脚本（CLEAN 去代理、ulimit 65535、VLLM_USE_FLASHINFER_SAMPLER=0）。
#   输出：/home/qch/qwen_throughput/<case>/logs/<tag>/ 与 results/<tag>.json；汇总 sweep.csv
set -uo pipefail
ulimit -n 65535 2>/dev/null || true

VENV=/home/qch/venv-vllm
PY="$VENV/bin/python"
MODEL=/home/qch/models/Qwen3-0.6B
OUTDIR="${OUTDIR:-/home/qch/qwen_throughput}"
PORT="${PORT:-8848}"
WARMUPS="${WARMUPS:-16}"
MAXLEN="${MAXLEN:-4096}"
MAXBS="${MAXBS:-1360}"          # 128/128 用；1024/1024 传 MAXBS=173
CONC_LIST="${CONC_LIST:-64 128 256 512 1024 1360}"
IN_LEN="${IN_LEN:-128}"
OUT_LEN="${OUT_LEN:-128}"

CLEAN=(env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD -u LD_AUDIT -u LD_DEBUG -u LD_DEBUG_OUTPUT
       -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY
       -u no_proxy -u NO_PROXY
       -u LD_BIND_NOT -u LD_PROFILE -u VLLM_TORCH_PROFILER_DIR -u PROFILER_CONFIG -u TORCH_PROFILER_DIR
       CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp VLLM_USE_FLASHINFER_SAMPLER=0)

CASE_DIR="$OUTDIR/in${IN_LEN}_out${OUT_LEN}"
mkdir -p "$CASE_DIR/logs" "$CASE_DIR/results" /home/qch/tmp
CSV="$CASE_DIR/sweep.csv"
[[ -f "$CSV" ]] || echo "conc,max_num_seqs,ok,failed,out_tok_s,total_tok_s,ttft_med_ms,tpot_med_ms,duration_s,max_running,max_waiting,max_kv_pct,preempt" > "$CSV"

run_phase() {
  local conc="$1" bs="$2" tag="$3"
  local dir="$CASE_DIR/logs/$tag"
  mkdir -p "$dir"
  local srv="$dir/server.log" bench="$dir/bench.log" res="$CASE_DIR/results/$tag.json"
  local bat_args=()
  [[ "$bs" -gt 2048 ]] && bat_args=(--max-num-batched-tokens "$bs")

  echo
  echo "########## $tag: in=$IN_LEN out=$OUT_LEN conc=$conc max_num_seqs=$bs $(date -u +%FT%TZ) ##########"
  "${CLEAN[@]}" "$PY" -m vllm.entrypoints.openai.api_server \
      --host 127.0.0.1 --port "$PORT" --model "$MODEL" --trust-remote-code --dtype auto \
      --max-model-len "$MAXLEN" --max-num-seqs "$bs" \
      --gpu-memory-utilization 0.9 --kv-cache-dtype auto --enable-chunked-prefill \
      --compilation-config '{"cudagraph_mode":"FULL_DECODE_ONLY","mode":0}' \
      --async-scheduling --no-enable-prefix-caching --tensor-parallel-size 1 \
      "${bat_args[@]}" > "$srv" 2>&1 &
  local SPID=$!
  local ok=0
  for _ in $(seq 1 240); do
    if ! kill -0 "$SPID" 2>/dev/null; then echo "!! server exited early"; tail -30 "$srv"; return 20; fi
    if curl -sf --noproxy '*' --max-time 3 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then ok=1; break; fi
    sleep 3
  done
  if [[ $ok -ne 1 ]]; then echo "!! server health timeout"; tail -30 "$srv"; kill $SPID 2>/dev/null; wait $SPID 2>/dev/null; return 21; fi
  echo "server healthy (kv: $(grep -m1 -oE 'GPU KV cache size: [0-9,]+' "$srv"))"

  "${CLEAN[@]}" timeout 3600 "$PY" -m vllm.entrypoints.cli.main bench serve \
      --backend vllm \
      --num_prompts "$conc" --num-warmups "$WARMUPS" --max-concurrency "$conc" \
      --dataset_name random --random_input_len "$IN_LEN" --random_output_len "$OUT_LEN" \
      --host 127.0.0.1 --port "$PORT" --model "$MODEL" --trust-remote-code \
      --ignore_eos --top_p 1 --top_k -1 --temperature 0 --seed 42 \
      --save-result --result-dir "$CASE_DIR/results" --result_filename "$tag.json" \
      > "$bench" 2>&1
  echo "bench_rc=$?"
  local okn fail out_t total_t ttft tpot dur
  okn=$(grep -m1 -oE 'Successful requests: +[0-9]+' "$bench" | grep -oE '[0-9]+$')
  fail=$(grep -m1 -oE 'Failed requests: +[0-9]+' "$bench" | grep -oE '[0-9]+$')
  out_t=$(grep -m1 -oE 'Output token throughput \(tok/s\): +[0-9.]+' "$bench" | grep -oE '[0-9.]+$')
  total_t=$(grep -m1 -oE 'Total token throughput \(tok/s\): +[0-9.]+' "$bench" | grep -oE '[0-9.]+$')
  ttft=$(grep -m1 -oE 'Median TTFT \(ms\): +[0-9.]+' "$bench" | grep -oE '[0-9.]+$')
  tpot=$(grep -m1 -oE 'Median TPOT \(ms\): +[0-9.]+' "$bench" | grep -oE '[0-9.]+$')
  dur=$(grep -m1 -oE 'Benchmark duration \(s\): +[0-9.]+' "$bench" | grep -oE '[0-9.]+$')
  local stats
  stats=$(grep -oE 'Running: [0-9]+ reqs, Waiting: [0-9]+ reqs, GPU KV cache usage: [0-9.]+%' "$srv" \
    | awk '{r=$2; w=$5; k=$11; sub("%","",k); if (r>mr) mr=r; if (w>mw) mw=w; if (k>mk) mk=k; n++} END {printf "%d,%d,%s", mr+0, mw+0, mk+0}')
  local preempt
  preempt=$(grep -ci preempt "$srv" || true)
  echo "ok=$okn fail=$fail out=$out_t total=$total_t ttft=$ttft tpot=$tpot dur=$dur stats=$stats preempt=$preempt"
  echo "$conc,$bs,${okn:-0},${fail:-0},${out_t:-0},${total_t:-0},${ttft:-0},${tpot:-0},${dur:-0},$stats,$preempt" >> "$CSV"

  kill "$SPID" 2>/dev/null; wait "$SPID" 2>/dev/null
  echo "phase_${tag}_done"
}

echo "### qwen throughput sweep in=$IN_LEN out=$OUT_LEN MAXBS=$MAXBS concs=$CONC_LIST $(date -u +%FT%TZ)"
echo "### env: $(hostname) $(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader | head -1)"
for c in $CONC_LIST; do
  run_phase "$c" "$MAXBS" "c${c}"
  sleep 3
done
echo
echo "### sweep summary ($CSV)"
cat "$CSV"
date -u +%FT%TZ > "$CASE_DIR/done"
echo "### qwen throughput sweep done $(date -u +%FT%TZ)"
