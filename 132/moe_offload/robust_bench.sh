#!/usr/bin/env bash
# Robustness check for the NZMOE CPU kernel: same kernel, different expert sets / layers / seeds.
# Run inside container cpu_moe. Compares reference build vs the vpermw variant (x86_a7.cpp).
set -euo pipefail
[[ -f /.dockerenv ]] || { echo "[env] ERROR: run inside cpu_moe container" >&2; exit 1; }

WORK=/home/qch/moe-offload
PY=python3
MODEL=/data/weights/DeepSeek-V4.1-Flash-1017
REF="$WORK/work_cpu_only/package"
VAR="${VAR:-$WORK/work_a7/package}"

export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

run_one() {
  local tag=$1; shift
  echo "==== $tag ===="
  echo "--- ref ---"
  PYTHONPATH="$REF:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 100 --unique-experts "$@"
  echo "--- variant ---"
  PYTHONPATH="$VAR:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 100 --unique-experts "$@"
}

# 1. original fixed set (layer 0, experts 0-5)
run_one "L0 experts 0-5 (baseline set)" --experts 6 --real "$MODEL" --layer 0

# 2. random expert sets, different seeds
run_one "L0 random experts seed=1" --experts 6 --random-experts --seed 1 --real "$MODEL" --layer 0
run_one "L0 random experts seed=2" --experts 6 --random-experts --seed 2 --real "$MODEL" --layer 0
run_one "L0 random experts seed=3" --experts 6 --random-experts --seed 3 --real "$MODEL" --layer 0

# 3. explicit far-apart experts
run_one "L0 experts 100,150,200,250,300,383" --expert-ids 100,150,200,250,300,383 --real "$MODEL" --layer 0

# 4. different layer
run_one "L20 experts 0-5" --experts 6 --real "$MODEL" --layer 20

# 5. more experts / more routes: 2 tokens x topk=6 = 12 distinct experts
echo "==== L0 12 experts (tokens=2) ===="
echo "--- ref ---"
PYTHONPATH="$REF:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 2 --iters 100 --unique-experts --experts 12 --real "$MODEL" --layer 0
echo "--- variant ---"
PYTHONPATH="$VAR:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 2 --iters 100 --unique-experts --experts 12 --real "$MODEL" --layer 0
