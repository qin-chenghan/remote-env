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
SRC="$WORK/cpu_moe_compute"

echo "[build] 1. plain build (exists: $BUILD)"
ls -la "$BUILD/package/cpu_moe_compute/_kernels"*.so

echo "[build] 2. PROFILE_BALANCE build (separate dir, no source change)"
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
ls -la "$PB/package/cpu_moe_compute/_kernels"*.so

export PYTHONPATH="$PB/package:$WORK"
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

echo "[run] 3. smoke (PROFILE_BALANCE build)"
$PY "$WORK/cpu_only_bench.py" smoke

echo "[run] 4. PROFILE_BALANCE: real weights, layer0 experts 0-5, tokens=1, topk=6"
echo "--- 4 threads, 10 iters ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 10 --warmup 2 --unique-experts --experts 6 --real "$MODEL" --layer 0 2>&1 | grep -E "PROFILE_BALANCE|event" | tail -30
echo "--- 32 threads, 10 iters ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 10 --warmup 2 --unique-experts --experts 6 --real "$MODEL" --layer 0 2>&1 | grep -E "PROFILE_BALANCE|event" | tail -30
