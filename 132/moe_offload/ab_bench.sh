#!/usr/bin/env bash
# Variant kernel tests on 132 (container cpu_moe): numeric check + perf.
# Usage: bash ab_bench.sh <name> <src.cpp>
set -euo pipefail
[[ -f /.dockerenv ]] || { echo "[env] ERROR: run inside cpu_moe container" >&2; exit 1; }

NAME=$1
SRC_CPP=$2
WORK=/home/qch/moe-offload
SRC="$WORK/cpu_moe_compute"
PY=python3
MODEL=/data/weights/DeepSeek-V4.1-Flash-1017
REF="$WORK/work_cpu_only/package"
OUTDIR="$WORK/work_$NAME/package"
X86="$SRC/cpu_moe/backend/csrc/compute/x86.cpp"
restore() { [[ -f "$X86.orig" ]] && mv -f "$X86.orig" "$X86"; }
trap restore EXIT

echo "[build] $NAME"
if [[ ! -f "$OUTDIR/cpu_moe_compute/_kernels.cpython-311-x86_64-linux-gnu.so" ]]; then
  cp -f "$X86" "$X86.orig"
  cp -f "$WORK/$SRC_CPP" "$X86"
  rm -rf "$WORK/work_$NAME"
  mkdir -p "$WORK/work_$NAME"
  cmake -S "$SRC/cpu_moe/backend" -B "$WORK/work_$NAME/cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DPython_EXECUTABLE="$(command -v $PY)" \
    -Dpybind11_DIR="$($PY -m pybind11 --cmakedir)" \
    > "$WORK/work_$NAME/cmake.log" 2>&1 || { tail -40 "$WORK/work_$NAME/cmake.log"; exit 1; }
  cmake --build "$WORK/work_$NAME/cmake" --parallel 16 > "$WORK/work_$NAME/build.log" 2>&1 || { tail -60 "$WORK/work_$NAME/build.log"; exit 1; }
  cmake --install "$WORK/work_$NAME/cmake" --prefix "$OUTDIR" > "$WORK/work_$NAME/install.log" 2>&1 || { tail -40 "$WORK/work_$NAME/install.log"; exit 1; }
  restore
fi
ls -la "$OUTDIR/cpu_moe_compute/_kernels"*.so

export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

echo "[test] numeric $NAME vs reference"
PYTHONPATH="$REF:$WORK" $PY "$WORK/cpu_only_bench.py" once --threads 1 --tokens 1 --experts 6 --real "$MODEL" --layer 0 --out "$WORK/out_ref_$NAME.npy" >/dev/null
PYTHONPATH="$OUTDIR:$WORK" $PY "$WORK/cpu_only_bench.py" once --threads 1 --tokens 1 --experts 6 --real "$MODEL" --layer 0 --out "$WORK/out_${NAME}.npy" >/dev/null
$PY - "$WORK/out_ref_$NAME.npy" "$WORK/out_${NAME}.npy" <<'PY'
import sys, numpy as np
a = np.load(sys.argv[1]); b = np.load(sys.argv[2])
def f(x):
    return (x.astype(np.uint32) << 16).view(np.float32)
fa, fb = f(a), f(b)
d = np.abs(fa - fb); r = d / (np.abs(fa) + 1e-6)
print('numeric: max_abs', float(d.max()), 'max_rel', float(r.max()), 'exact_frac', float((fa == fb).mean()))
PY

echo "[perf] $NAME real weights topk=6 tokens=1"
for t in 4 32; do
  echo "--- threads=$t ---"
  PYTHONPATH="$OUTDIR:$WORK" $PY "$WORK/cpu_only_bench.py" perf --threads $t --tokens 1 --iters 200 --unique-experts --experts 6 --real "$MODEL" --layer 0
done
