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

echo "[run] 3. perf: tokens=1, topk=6, unique experts"
echo "--- 4 threads, consecutive cpus ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts
echo "--- 4 threads, spread=4 (64,68,72,76) ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --spread 4
echo "--- 32 threads ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 200 --unique-experts
echo "--- 4 threads, 6 experts only (tiny working set) ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --experts 6
echo "--- 4 threads, topk=1 ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 4 --tokens 1 --iters 200 --unique-experts --topk 1
echo "--- 32 threads, topk=1 ---"
$PY "$WORK/cpu_only_bench.py" perf --threads 32 --tokens 1 --iters 200 --unique-experts --topk 1

echo "[run] 4. single-core memory copy bandwidth (17.7MB per expert)"
for n in 1 4 32; do
  $PY "$WORK/cpu_only_bench.py" bw --procs $n --mb 17.7 --iters 200
done

echo "[run] 5. hardware info"
lscpu | grep -E "Model name|CPU\(s\)|Thread|Core|Socket|L3|NUMA" | head -20
numactl --hardware 2>/dev/null | head -20 || cat /sys/devices/system/node/node1/cpulist
