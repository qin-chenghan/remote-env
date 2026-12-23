#!/usr/bin/env bash
# A+B kernel optimization test on 132 (container cpu_moe).
# Builds reference (work_cpu_only) and optimized (work_ab) plain _kernels,
# verifies numeric agreement on real weights, then benchmarks 4/32 threads.
set -euo pipefail
[[ -f /.dockerenv ]] || { echo "[env] ERROR: run inside cpu_moe container" >&2; exit 1; }

WORK=/home/qch/moe-offload
SRC="$WORK/cpu_moe_compute"
PY=python3
MODEL=/data/weights/DeepSeek-V4.1-Flash-1017
REF="$WORK/work_cpu_only/package"
AB="$WORK/work_ab/package"

echo "[build] 1. optimized kernel (work_ab)"
if [[ ! -f "$AB/cpu_moe_compute/_kernels.cpython-311-x86_64-linux-gnu.so" ]]; then
  cp -f "$SRC/cpu_moe/backend/csrc/compute/x86.cpp" "$SRC/cpu_moe/backend/csrc/compute/x86.cpp.orig"
  cp -f "$WORK/x86_opt.cpp" "$SRC/cpu_moe/backend/csrc/compute/x86.cpp"
  rm -rf "$WORK/work_ab"
  mkdir -p "$WORK/work_ab"
  cmake -S "$SRC/cpu_moe/backend" -B "$WORK/work_ab/cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DPython_EXECUTABLE="$(command -v $PY)" \
    -Dpybind11_DIR="$($PY -m pybind11 --cmakedir)" \
    > "$WORK/work_ab/cmake.log" 2>&1 || { tail -40 "$WORK/work_ab/cmake.log"; exit 1; }
  cmake --build "$WORK/work_ab/cmake" --parallel 16 > "$WORK/work_ab/build.log" 2>&1 || { tail -60 "$WORK/work_ab/build.log"; exit 1; }
  cmake --install "$WORK/work_ab/cmake" --prefix "$AB" > "$WORK/work_ab/install.log" 2>&1 || { tail -40 "$WORK/work_ab/install.log"; exit 1; }
fi
ls -la "$AB/cpu_moe_compute/_kernels"*.so

export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

echo "[test] 2. numeric check: reference vs optimized (real weights, layer0 experts 0-5, tokens=1)"
PYTHONPATH="$REF:$WORK" $PY "$WORK/cpu_only_bench.py" once --threads 1 --tokens 1 --experts 6 --real "$MODEL" --layer 0 --out "$WORK/out_ref.npy"
PYTHONPATH="$AB:$WORK"  $PY "$WORK/cpu_only_bench.py" once --threads 1 --tokens 1 --experts 6 --real "$MODEL" --layer 0 --out "$WORK/out_ab.npy"
$PY - <<'PY'
import numpy as np
a = np.load('/home/qch/moe-offload/out_ref.npy').astype(np.float64)
b = np.load('/home/qch/moe-offload/out_ab.npy').astype(np.float64)
def bf16_to_f32(x):
    u = x.astype(np.uint32) << 16
    return u.view(np.float32)
fa, fb = bf16_to_f32(a), bf16_to_f32(b)
diff = np.abs(fa - fb)
rel = diff / (np.abs(fa) + 1e-6)
print('shape', fa.shape, 'max_abs_diff', float(diff.max()), 'max_rel_diff', float(rel.max()),
      'exact_match_frac', float((fa == fb).mean()), 'nonzero', int(np.count_nonzero(fa)))
PY

echo "[perf] 3. reference vs optimized, real weights, topk=6, tokens=1"
for t in 4 32; do
  echo "--- threads=$t reference ---"
  PYTHONPATH="$REF:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads $t --tokens 1 --iters 200 --unique-experts --experts 6 --real "$MODEL" --layer 0
  echo "--- threads=$t optimized ---"
  PYTHONPATH="$AB:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads $t --tokens 1 --iters 200 --unique-experts --experts 6 --real "$MODEL" --layer 0
done

echo "[restore] 4. restore original x86.cpp"
if [[ -f "$SRC/cpu_moe/backend/csrc/compute/x86.cpp.orig" ]]; then
  mv -f "$SRC/cpu_moe/backend/csrc/compute/x86.cpp.orig" "$SRC/cpu_moe/backend/csrc/compute/x86.cpp"
fi
echo "[done]"
