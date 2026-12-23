#!/usr/bin/env bash
# CPU-only cpu_moe_compute benchmark on 132 (container cpu_moe), no NPU / vLLM.
set -euo pipefail

if [[ ! -f /.dockerenv ]]; then
  echo "[env] ERROR: run inside cpu_moe container" >&2
  exit 1
fi

WORK=/home/qch/moe-offload
mkdir -p "$WORK/work_cpu_only"
SRC="$WORK/cpu_moe_compute"
BUILD="$WORK/work_cpu_only"
PY=python3

echo "[build] 1. plain build (already exists: $BUILD)"
ls -la "$BUILD/package/cpu_moe_compute/_kernels"*.so

export PYTHONPATH="$BUILD/package:$WORK"
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

echo "[run] 2. smoke"
$PY "$WORK/cpu_only_bench.py" smoke

echo "[run] 3. zero-route overhead (active=0: submit+sync only)"
for t in 4 32; do
  $PY "$WORK/cpu_only_bench.py" perf --threads $t --tokens 1 --iters 200 --zero
done

echo "[run] 4. real pages (touched weights), unique experts"
echo "--- 4 threads, topk=6 ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts
echo "--- 32 threads, topk=6 ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 200 --unique-experts
echo "--- 4 threads, topk=1 ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --topk 1
echo "--- 32 threads, topk=1 ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 200 --unique-experts --topk 1
echo "--- 4 threads, topk=6, 6 experts only ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --experts 6

echo "[run] 5. per-thread breakdown with PROFILE_BALANCE (separate build dir)"
PB="$WORK/work_cpu_only_pb"
if [[ ! -f "$PB/package/cpu_moe_compute/_kernels.cpython-311-x86_64-linux-gnu.so" ]]; then
  rm -rf "$PB"
  mkdir -p "$PB"
  cmake -S "$SRC/cpu_moe/backend" -B "$PB/cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DPython_EXECUTABLE="$(command -v $PY)" \
    -Dpybind11_DIR="$($PY -m pybind11 --cmakedir)" \
    -DCMAKE_CXX_FLAGS="-DPROFILE_BALANCE" \
    > "$PB/cmake.log" 2>&1 || { tail -40 "$PB/cmake.log"; exit 1; }
  cmake --build "$PB/cmake" --parallel 16 > "$PB/build.log" 2>&1 || { tail -60 "$PB/build.log"; exit 1; }
  cmake --install "$PB/cmake" --prefix "$PB/package" > "$PB/install.log" 2>&1 || { tail -40 "$PB/install.log"; exit 1; }
fi
export PYTHONPATH="$PB/package:$WORK"
echo "--- 4 threads, topk=6, 20 iters (PROFILE_BALANCE lines) ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 20 --warmup 2 --unique-experts 2>&1 | grep -E "PROFILE_BALANCE|event" | tail -25
echo "--- 32 threads, topk=6, 20 iters (PROFILE_BALANCE lines) ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 20 --warmup 2 --unique-experts 2>&1 | grep -E "PROFILE_BALANCE|event" | tail -25
