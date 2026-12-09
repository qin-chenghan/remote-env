#!/usr/bin/env bash
# 在 165 的 v0.23.0 容器里跑一个 case：开 PMU 计数器 -> vllm bench serve 发请求 -> 关计数器 -> 出报告。
# 用法：pmu_case.sh <输入长度> <输出长度> <结果目录>
set -uo pipefail

IN="${1:?输入长度}"
OUT="${2:?输出长度}"
RES="${3:?结果目录}"
PORT="${PORT:-8848}"
MODEL="${MODEL:-/model/Qwen/Qwen3-32B-W8A8}"
PROBE=/home/qch/tools/remote-env/165/pmu/pmu_probe.py

mkdir -p "$RES"
python3 "$PROBE" start --out "$RES" || { echo "START_FAILED"; exit 1; }
sleep 2

python3 -m vllm.entrypoints.cli.main bench serve \
  --backend vllm \
  --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len "$IN" --random-output-len "$OUT" \
  --host 127.0.0.1 --port "$PORT" --model "$MODEL" --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 \
  --save-result --result-dir "$RES" --result-filename "bench.json" \
  > "$RES/bench.log" 2>&1
bench_rc=$?
echo "bench rc=$bench_rc"

python3 "$PROBE" stop --out "$RES" || { echo "STOP_FAILED"; exit 1; }
python3 "$PROBE" report --out "$RES" > "$RES/report.json" 2>&1
tail -5 "$RES/bench.log" | cut -c1-140
exit $bench_rc
