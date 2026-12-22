#!/usr/bin/env bash
# Build V4.1-adapted CPU MoE stack inside the cpu_moe container.
# Idempotent: skips builds whose artifacts already exist (FORCE=1 rebuilds).
set -euo pipefail

FORK=${FORK:-/home/qch/moe-offload/vllm-ascend}
CPU_REPO=${CPU_REPO:-/home/qch/moe-offload/cpu_moe_compute}
WORK=${WORK:-/home/qch/moe-offload/work}
INSTALLED=${INSTALLED:-/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend}
SOC=${SOC:-ascend950pr_9599}
PY=${PY:-python3}
FORCE=${FORCE:-0}

if [[ ! -f /.dockerenv ]]; then
  echo "[env] ERROR: run inside cpu_moe container" >&2
  exit 1
fi

if ! $PY -c "import acl" >/dev/null 2>&1; then
  source /usr/local/Ascend/ascend-toolkit/set_env.sh
fi
export ASCEND_HOME_PATH=${ASCEND_HOME_PATH:-/usr/local/Ascend/cann-9.2.0}
echo "[build] ASCEND_HOME_PATH=$ASCEND_HOME_PATH"

mkdir -p "$WORK"

echo "[build] 1. _build_info.py"
cat > "$FORK/vllm_ascend/_build_info.py" <<'PY'
# Auto-generated file
__device_type__ = 'A5'
PY

echo "[build] 2. reuse installed _cann_ops_custom (custom_transformer op_api/kernels)"
if [[ ! -d "$FORK/vllm_ascend/_cann_ops_custom/vendors/custom_transformer" ]]; then
  mkdir -p "$FORK/vllm_ascend/_cann_ops_custom"
  cp -a "$INSTALLED/_cann_ops_custom/vendors" "$FORK/vllm_ascend/_cann_ops_custom/"
  echo "[build] copied vendors -> $FORK/vllm_ascend/_cann_ops_custom/vendors"
else
  echo "[build] vendors already present"
fi

echo "[build] 3. build vllm_ascend_C (cmake, skip build_aclnn)"
EXT="$FORK/vllm_ascend/vllm_ascend_C.cpython-311-x86_64-linux-gnu.so"
if [[ "$FORCE" == "1" || ! -f "$EXT" ]]; then
  PY_INC=$($PY -c "import sysconfig; print(sysconfig.get_path('include'))")
  PY_EXE=$(command -v $PY)
  NPU_PATH=$($PY -c "import importlib.util, os; print(os.path.dirname(importlib.util.find_spec('torch_npu').origin))")
  PYBIND_DIR=$($PY -m pybind11 --cmakedir)
  TORCH_PREFIX=$($PY -c "import torch; print(torch.utils.cmake_prefix_path)")
  echo "[build] NPU_PATH=$NPU_PATH PYBIND_DIR=$PYBIND_DIR"
  cmake -S "$FORK" -B "$WORK/vllm_ascend_C_build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$TORCH_PREFIX;$PYBIND_DIR" \
    -DPython_EXECUTABLE="$PY_EXE" \
    -DPYTHON_INCLUDE_PATH="$PY_INC" \
    -DASCEND_HOME_PATH="$ASCEND_HOME_PATH" \
    -DTORCH_NPU_PATH="$NPU_PATH" \
    -DSOC_VERSION="$SOC" \
    -DCMAKE_INSTALL_PREFIX="$FORK/vllm_ascend" \
    > "$WORK/vllm_ascend_C_cmake.log" 2>&1 || { tail -40 "$WORK/vllm_ascend_C_cmake.log"; exit 1; }
  cmake --build "$WORK/vllm_ascend_C_build" --target vllm_ascend_C -j "${BUILD_JOBS:-16}" \
    > "$WORK/vllm_ascend_C_build.log" 2>&1 || { tail -60 "$WORK/vllm_ascend_C_build.log"; exit 1; }
  cmake --install "$WORK/vllm_ascend_C_build" --component Unspecified \
    > "$WORK/vllm_ascend_C_install.log" 2>&1 || true
  # install target may not support components; fall back to direct copy
  if [[ ! -f "$EXT" ]]; then
    found=$(find "$WORK/vllm_ascend_C_build" -maxdepth 3 -name "vllm_ascend_C*.so" | head -1)
    [[ -n "$found" ]] && cp -f "$found" "$EXT"
  fi
  ls -la "$EXT"
else
  echo "[build] $EXT exists (FORCE=1 to rebuild)"
fi

echo "[build] 4. build cpu_moe_compute (CPU_MOE_BUILD_ASCEND=ON)"
CPU_PKG="$WORK/backend/package/cpu_moe_compute"
if [[ "$FORCE" == "1" || ! -f "$CPU_PKG/_kernels.cpython-311-x86_64-linux-gnu.so" || ! -f "$CPU_PKG/_dispatch.cpython-311-x86_64-linux-gnu.so" ]]; then
  PY_EXE=$(command -v $PY)
  PYBIND_DIR=$($PY -m pybind11 --cmakedir)
  rm -rf "$WORK/backend_cmake"
  cmake -S "$CPU_REPO/cpu_moe/backend" -B "$WORK/backend_cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DPython_EXECUTABLE="$PY_EXE" \
    -Dpybind11_DIR="$PYBIND_DIR" \
    -DCPU_MOE_BUILD_ASCEND=ON \
    -DCPU_MOE_SOC_VERSION="$SOC" \
    > "$WORK/backend_cmake.log" 2>&1 || { tail -40 "$WORK/backend_cmake.log"; exit 1; }
  cmake --build "$WORK/backend_cmake" --parallel "${BUILD_JOBS:-16}" \
    > "$WORK/backend_build.log" 2>&1 || { tail -60 "$WORK/backend_build.log"; exit 1; }
  cmake --install "$WORK/backend_cmake" --prefix "$WORK/backend/package" \
    > "$WORK/backend_install.log" 2>&1 || { tail -40 "$WORK/backend_install.log"; exit 1; }
  ls -la "$CPU_PKG" | head -20
else
  echo "[build] $CPU_PKG exists (FORCE=1 to rebuild)"
fi

echo "[build] 5. verify imports"
export PYTHONPATH="$FORK:$WORK/backend/package${PYTHONPATH:+:$PYTHONPATH}"
$PY - <<'PY'
import importlib
import vllm_ascend
from vllm_ascend.utils import is_deepseek_v41
print("vllm_ascend:", vllm_ascend.__file__)
print("is_deepseek_v41:", is_deepseek_v41({"model_type": "deepseek_v41"}))
from vllm_ascend.distributed.expert_transfer import cpu_moe
print("cpu_moe:", cpu_moe.__file__)
from cpu_moe_compute import _kernels, _dispatch
print("_kernels:", _kernels.__file__)
print("_dispatch:", _dispatch.__file__)
import torch
torch_npu = importlib.import_module("torch_npu")
import vllm_ascend.vllm_ascend_C  # noqa: F401
print("vllm_ascend_C ok")
PY
echo "[build] DONE"
