#!/usr/bin/env bash
# CPU-only cpu_moe_compute benchmark on 132 (container cpu_moe), no NPU / vLLM.
set -euo pipefail

if [[ ! -f /.dockerenv ]]; then
  echo "[env] ERROR: run inside cpu_moe container" >&2
  exit 1
fi

WORK=/home/qch/moe-offload
mkdir -p "$WORK/work_cpu_only"
BUILD="$WORK/work_cpu_only"
PY=python3
MODEL=/data/weights/DeepSeek-V4.1-Flash-1017

export PYTHONPATH="$BUILD/package:$WORK"
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

echo "[run] 1. smoke"
$PY "$WORK/cpu_only_bench.py" smoke

echo "[run] 2. real weights (layer 0, experts 0-5), topk=6, tokens=1"
echo "--- 4 threads ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --experts 6 --real "$MODEL" --layer 0
echo "--- 32 threads ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 200 --unique-experts --experts 6 --real "$MODEL" --layer 0

echo "[run] 3. synthetic zeros, same shape (control)"
echo "--- 4 threads ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --experts 6
echo "--- 32 threads ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 200 --unique-experts --experts 6

echo "[run] 4. real weights, tokens=8 / 48 (4 threads)"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 8,48 --iters 50 --unique-experts --experts 6 --real "$MODEL" --layer 0
echo "[run] 5. real weights, tokens=8 / 48 (32 threads)"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 8,48 --iters 50 --unique-experts --experts 6 --real "$MODEL" --layer 0
