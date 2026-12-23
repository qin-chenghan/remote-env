#!/usr/bin/env bash
# CPU-only cpu_moe_compute benchmark on 132 (container cpu_moe), no NPU / vLLM.
# Builds plain _kernels (CPU_MOE_BUILD_ASCEND=OFF) and runs smoke + perf.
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

if ! $PY -c "import torch" >/dev/null 2>&1; then
  :
fi

echo "[build] 1. plain cmake build (CPU_MOE_BUILD_ASCEND=OFF)"
if [[ ! -f "$BUILD/package/cpu_moe_compute/_kernels.cpython-311-x86_64-linux-gnu.so" ]]; then
  rm -rf "$BUILD/cmake"
  cmake -S "$SRC/cpu_moe/backend" -B "$BUILD/cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DPython_EXECUTABLE="$(command -v $PY)" \
    -Dpybind11_DIR="$($PY -m pybind11 --cmakedir)" \
    > "$BUILD/cmake.log" 2>&1 || { tail -40 "$BUILD/cmake.log"; exit 1; }
  cmake --build "$BUILD/cmake" --parallel 16 > "$BUILD/build.log" 2>&1 || { tail -60 "$BUILD/build.log"; exit 1; }
  cmake --install "$BUILD/cmake" --prefix "$BUILD/package" > "$BUILD/install.log" 2>&1 || { tail -40 "$BUILD/install.log"; exit 1; }
fi
ls -la "$BUILD/package/cpu_moe_compute/_kernels"*.so

export PYTHONPATH="$BUILD/package:$WORK"
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

echo "[run] 2. smoke"
$PY "$WORK/cpu_only_bench.py" smoke

echo "[run] 3. perf: 4 threads vs 32 threads"
for t in 4 32; do
  $PY "$WORK/cpu_only_bench.py" perf --threads "$t" --tokens 1,8,48 --iters 200
done
