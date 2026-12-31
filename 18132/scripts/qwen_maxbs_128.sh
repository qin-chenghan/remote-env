#!/usr/bin/env bash
# 18132: Qwen3-0.6B 128/128 最大并发（KV 容量不动点）+ 该点吞吐（无 litehost、无 trace）
#   流程同 32 的 32_128_probe.sh：
#     probe(max_num_seqs=2500) 读 KV 池 → 容量 c1 → 在 c1 跑一轮 → 读 KV → c2 ...
#     收敛（Waiting≈0 且容量>=bs）后在收敛点再跑一轮复测吞吐。
#   输出：/home/qch/qwen_maxbs/logs/<tag>/ 与 /home/qch/qwen_maxbs/results/<tag>.json
set -uo pipefail

# 2500 并发会瞬间建立大量 TCP 连接：ulimit -n 不够时 server 端 accept 被拒 → 客户端 Connection reset by peer
# （现象：warmup 16 条 OK，主 benchmark 全失败、server.log 无任何报错）
ulimit -n 65535 2>/dev/null || true
echo "### ulimit -n = $(ulimit -n)"

VENV=/home/qch/venv-vllm
PY="$VENV/bin/python"
MODEL=/home/qch/models/Qwen3-0.6B
OUTDIR="${OUTDIR:-/home/qch/qwen_maxbs}"
PORT="${PORT:-8848}"
CPU_RANGE="${CPU_RANGE:-192-255}"
WARMUPS="${WARMUPS:-16}"
MAXLEN="${MAXLEN:-4096}"
IN_LEN="${IN_LEN:-128}"
OUT_LEN="${OUT_LEN:-128}"
PROBE_SEQS="${PROBE_SEQS:-2500}"
MAX_ITERS="${MAX_ITERS:-4}"
TASKSET=""
command -v taskset >/dev/null && TASKSET="taskset -c $CPU_RANGE"

mkdir -p "$OUTDIR/logs" "$OUTDIR/results" /home/qch/tmp

CLEAN=(env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD -u LD_AUDIT -u LD_DEBUG -u LD_DEBUG_OUTPUT
       -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY
       -u no_proxy -u NO_PROXY
       -u LD_BIND_NOT -u LD_PROFILE -u VLLM_TORCH_PROFILER_DIR -u PROFILER_CONFIG -u TORCH_PROFILER_DIR
       CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp VLLM_USE_FLASHINFER_SAMPLER=0)

# ---------- 一轮：起 server → 读 KV → bench serve → 停 server ----------
run_phase() {
  local bs="$1" tag="$2"
  local dir="$OUTDIR/logs/$tag"
  mkdir -p "$dir"
  local srv="$dir/server.log" bench="$dir/bench.log" res="$OUTDIR/results/$tag.json"
  local bat_args=()
  [[ "$bs" -gt 2048 ]] && bat_args=(--max-num-batched-tokens "$bs")

  echo
  echo "########## phase $tag: max_num_seqs=$bs prompts=$bs conc=$bs $(date -u +%FT%TZ) ##########"
  $TASKSET "${CLEAN[@]}" "$PY" -m vllm.entrypoints.openai.api_server \
      --host 127.0.0.1 --port "$PORT" --model "$MODEL" --trust-remote-code --dtype auto \
      --max-model-len "$MAXLEN" --max-num-seqs "$bs" \
      --gpu-memory-utilization 0.9 --kv-cache-dtype auto \
      --enable-chunked-prefill \
      --compilation-config '{"cudagraph_mode":"FULL_DECODE_ONLY","mode":0}' \
      --async-scheduling --no-enable-prefix-caching \
      --tensor-parallel-size 1 \
      "${bat_args[@]}" > "$srv" 2>&1 &
  local SPID=$!
  # health 轮询用 curl（别再用 $PY：sitecustomize 会加载 vllm 很重、且带 CUDA 初始化）
  local ok=0
  for _ in $(seq 1 240); do
    if ! kill -0 "$SPID" 2>/dev/null; then echo "!! server exited early"; tail -30 "$srv"; return 20; fi
    if curl -sf --noproxy '*' --max-time 3 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then ok=1; break; fi
    sleep 5
  done
  if [[ $ok -ne 1 ]]; then echo "!! server health timeout"; tail -50 "$srv"; kill $SPID 2>/dev/null; wait $SPID 2>/dev/null; return 21; fi
  echo "server healthy"

  local KV
  KV=$(grep -m1 -oE 'GPU KV cache size: [0-9,]+' "$srv" | tr -dc 0-9)
  echo "gpu_kv_cache_tokens=$KV"
  grep -m1 -E 'Maximum concurrency for' "$srv" || true

  "${CLEAN[@]}" timeout 2400 "$PY" -m vllm.entrypoints.cli.main bench serve \
      --backend vllm \
      --num_prompts "$bs" --num-warmups "$WARMUPS" --max-concurrency "$bs" \
      --dataset_name random --random_input_len "$IN_LEN" --random_output_len "$OUT_LEN" \
      --host 127.0.0.1 --port "$PORT" --model "$MODEL" --trust-remote-code \
      --ignore_eos --top_p 1 --top_k -1 --temperature 0 --seed 42 \
      --save-result --result-dir "$OUTDIR/results" --result_filename "$tag.json" \
      > "$bench" 2>&1
  echo "bench_rc=$?"
  grep -E 'Successful requests|Failed requests|Benchmark duration|Request throughput|Output token throughput|Peak output|Total token throughput|Median TTFT|Median TPOT' "$bench" | head -12

  echo "-- server slice (peak Running/Waiting/KV) --"
  grep -oE 'Running: [0-9]+ reqs, Waiting: [0-9]+ reqs, GPU KV cache usage: [0-9.]+%' "$srv" \
    | awk '{r=$2; w=$5; k=$11; sub("%","",k); if (r>mr) mr=r; if (w>mw) mw=w; if (k>mk) mk=k; n++} END {printf "samples=%d max_running=%d max_waiting=%d max_kv=%s%%\n", n, mr, mw, mk}'
  echo "preempt_count=$(grep -ci preempt "$srv" || true)"

  kill "$SPID" 2>/dev/null; wait "$SPID" 2>/dev/null
  echo "phase_${tag}_done"
}

cap_of() { # KV tokens -> 128/128 容量 (99%)
  local kv="$1"; [[ -n "$kv" && "$kv" -gt 0 ]] && echo $(( kv * 99 / 100 / (IN_LEN + OUT_LEN) )) || echo 0
}

# ---------- 主流程：不动点迭代 ----------
echo "### qwen maxbs 128/128 start $(date -u +%FT%TZ)"
echo "### env: $(hostname) $(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader | head -1)"

run_phase "$PROBE_SEQS" probe
KV=$(grep -m1 '^gpu_kv_cache_tokens=' "$OUTDIR/logs/probe/server.log" 2>/dev/null | cut -d= -f2)
[[ -z "$KV" ]] && KV=$(grep -m1 -oE 'GPU KV cache size: [0-9,]+' "$OUTDIR/logs/probe/server.log" | tr -dc 0-9)
BS=$(cap_of "$KV")
echo "probe KV=$KV -> BS=$BS"
[[ "$BS" -ge 1 ]] || { echo "!! cannot derive BS from probe"; echo "FAIL" > "$OUTDIR/done"; exit 30; }
(( BS > PROBE_SEQS )) && BS=$PROBE_SEQS

FINAL_BS=""
for i in $(seq 1 "$MAX_ITERS"); do
  sleep 3
  run_phase "$BS" "iter$i"
  KV=$(grep -m1 -oE 'GPU KV cache size: [0-9,]+' "$OUTDIR/logs/iter$i/server.log" | tr -dc 0-9)
  NEWBS=$(cap_of "$KV")
  MW=$(grep -oE 'Running: [0-9]+ reqs, Waiting: [0-9]+ reqs' "$OUTDIR/logs/iter$i/server.log" \
        | awk '{if ($5>w) w=$5} END {print w+0}')
  echo "iter$i: bs=$BS KV=$KV cap=$NEWBS max_waiting=$MW"
  if (( MW <= 0 )); then
    echo "converged: bs=$BS (waiting=0)"; FINAL_BS=$BS; break
  fi
  if (( NEWBS == BS )); then echo "converged(fixed): bs=$BS"; FINAL_BS=$BS; break; fi
  BS=$NEWBS
  FINAL_BS=$BS
done

echo
echo "########## final: 在收敛点 bs=$FINAL_BS 再跑一轮复测吞吐 ##########"
sleep 3
run_phase "$FINAL_BS" final

echo
echo "### SUMMARY"
echo "probe_kv=$(grep -c . "$OUTDIR/logs/probe/server.log" >/dev/null && echo ok)"
echo "final_bs=$FINAL_BS"
grep -E 'Output token throughput|Total token throughput|Request throughput|Median TTFT|Median TPOT|Successful requests|Failed requests' "$OUTDIR/logs/final/bench.log" | head -10
date -u +%FT%TZ > "$OUTDIR/done"
echo "### qwen maxbs done $(date -u +%FT%TZ)"
