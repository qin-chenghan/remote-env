#!/usr/bin/env bash
# CPU MoE for DeepSeek-V4.1-Flash-1017 on the V2 expert-offload stack (qin-chenghan fork).
# Adapted from the 153 refer run_cpu_moe.sh (which targeted DeepSeek V4 + old v1 stack).
# Check only (no model/NPU initialization): CPU_MOE_CHECK_ONLY=1 bash run_cpu_moe_v41.sh
set -eo pipefail

if [[ ! -f /.dockerenv ]]; then
  echo "[env] ERROR: run inside cpu_moe container" >&2
  exit 1
fi
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
WORKSPACE=/home/qch/moe-offload
ASCEND_REPO="$WORKSPACE/vllm-ascend"
CPU_REPO="$WORKSPACE/cpu_moe_compute"
BUILD_ROOT="$WORKSPACE/work"
CPU_BUILD="$BUILD_ROOT/backend/package"
MODEL_PATH=${MODEL_PATH:-/data/weights/DeepSeek-V4.1-Flash-1017}
cd "$SCRIPT_DIR"
export PYTHONDONTWRITEBYTECODE=1

CARDS=${NPU:-4}
PORT=${PORT:-8144}
MAX_SEQS=${MAX_SEQS:-1}
SERVED_NAME=${SERVED_NAME:-dsv41}
GPU_MEM=${GPU_MEM:-0.90}
MOE_DEBUG=false

export VLLM_LOGGING_LEVEL=INFO
export PYTHONUNBUFFERED=1

export OMP_NUM_THREADS=1
export MKL_NUM_THREADS=1

# CPU expert compute threads (32 for first bring-up; the task target is 4).
export CPU_THREADS="${CPU_THREADS:-32}"

PROFILE_ROOT="$WORKSPACE/prof_traces/shared_nz"
RUN_STAMP="$(date +%Y%m%d-%H%M%S)-$$"
PROF_RAW_DIR="$PROFILE_ROOT/$RUN_STAMP"
mkdir -p "$PROF_RAW_DIR"
ln -sfn "$PROF_RAW_DIR" "$PROFILE_ROOT/latest"
LOG_DIR="$PROF_RAW_DIR/logs"
mkdir -p "$LOG_DIR"

export TMPDIR=${TMPDIR:-/tmp}
mkdir -p "$TMPDIR"

if ! python3 -c "import acl" >/dev/null 2>&1; then
  source /usr/local/Ascend/ascend-toolkit/set_env.sh
  echo "[env] source CANN"
fi

export KT_MOE_PIN_WEIGHTS=1
export KT_MOE_CORE_OFFSET=0
unset KT_MOE_RT_PRIORITY

NUMA_NODE=1 CPU_THREADS="$CPU_THREADS" python3 - <<'CPU_TOPOLOGY' || exit $?
from pathlib import Path
import json, os

def cpus(text):
    result = set()
    for part in text.strip().split(','):
        first, sep, last = part.partition('-')
        result.update(range(int(first), int(last) + 1) if sep else [int(first)])
    return result

def physical(cpu):
    topology = Path(f'/sys/devices/system/cpu/cpu{cpu}/topology')
    return (int((topology/'physical_package_id').read_text()),
            int((topology/'core_id').read_text()))

node = int(os.environ['NUMA_NODE'])
node_cpus = cpus(Path(f'/sys/devices/system/node/node{node}/cpulist').read_text())
cores = {}
for cpu in sorted(node_cpus):
    cores.setdefault(physical(cpu), cpu)
count = int(os.environ['CPU_THREADS'])
offset = int(os.environ.get('KT_MOE_CORE_OFFSET', '0'))
if count < 1 or offset < 0 or offset + count > len(cores):
    raise SystemExit('CPU expert thread count/core offset exceeds NUMA physical cores')
workers = list(cores.values())[offset:offset + count]
print('[cpu-moe-affinity] ' + json.dumps({'compute_numa': node, 'workers': workers, 'physical_cores': len(cores)}))
CPU_TOPOLOGY

if [ "${CPU_MOE_PHASE_TRACE:-1}" = "1" ]; then
  export KT_MOE_CPU_TRACE="$PROF_RAW_DIR/cpu_compute_%p.jsonl"
else
  unset KT_MOE_CPU_TRACE
fi
unset KT_MOE_LIFECYCLE_TRACE KT_MOE_LIFECYCLE_WORKERS
unset KT_MOE_TASK_TRACE KT_MOE_PAGE_TRACE
unset VLLM_ASCEND_CPU_MOE_TRACE VLLM_ASCEND_PROFILE_DIAG_LOG

# fork source first, then the built cpu_moe_compute package
export PYTHONPATH="$ASCEND_REPO:$CPU_BUILD:${PYTHONPATH:-}"
export ASCEND_CUSTOM_OPP_PATH="$ASCEND_REPO/vllm_ascend/_cann_ops_custom/vendors/custom_transformer:${ASCEND_CUSTOM_OPP_PATH:-}"
export LD_LIBRARY_PATH="$ASCEND_REPO/vllm_ascend/_cann_ops_custom/vendors/custom_transformer/op_api/lib:${LD_LIBRARY_PATH:-}"

# Import/build-source check only; does not initialize NPU or load the model.
numactl --cpunodebind=1 --preferred=1 python3 -B -P - "$ASCEND_REPO" "$CPU_BUILD" <<'PY' || exit $?
import importlib.util
from pathlib import Path
import sys

repo, cpu_build = (Path(arg).resolve() for arg in sys.argv[1:3])
spec = importlib.util.find_spec("vllm_ascend")
actual = Path(spec.origin).resolve() if spec is not None and spec.origin else None
expected = repo / "vllm_ascend" / "__init__.py"
if actual != expected:
    raise SystemExit(f"[env] ERROR: expected vllm_ascend from {expected}, got {actual}")
print(f"[env] vllm_ascend source: {actual}")

import torch
import torch_npu
from cpu_moe_compute import _kernels as cpu_kernels
if not Path(cpu_kernels.__file__).resolve().is_relative_to(cpu_build):
    raise SystemExit(f"[env] ERROR: unexpected CPU MoE backend: {cpu_kernels.__file__}")
for name in ("native_dispatch_api", "native_cpu_handle", "available_worker_pool_cpus"):
    if not hasattr(cpu_kernels, name):
        raise SystemExit(f"[env] ERROR: CPU MoE backend missing {name}")
if not hasattr(cpu_kernels.moe, "NZMOE"):
    raise SystemExit("[env] ERROR: CPU MoE backend missing shared NZ kernel")
if not hasattr(cpu_kernels.WorkerPoolConfig(), "subpool_cpus"):
    raise SystemExit("[env] ERROR: CPU MoE backend missing explicit worker placement")
import cpu_moe_compute._dispatch  # noqa: F401
from cpu_moe_compute.runtime import CpuMoeRuntime  # noqa: F401
print(f"[env] CPU MoE backend: {cpu_kernels.__file__}")

import vllm_ascend
from vllm_ascend.utils import is_deepseek_v41
print(f"[env] is_deepseek_v41 helper: {is_deepseek_v41({'model_type': 'deepseek_v41'})}")
from vllm_ascend.distributed.expert_transfer import cpu_moe
print(f"[env] expert_transfer.cpu_moe: {cpu_moe.__file__}")

from vllm_ascend.ascend_config import CpuMoeConfig
from cpu_moe_compute.placement.affinity import plan_cpu_moe_affinity
settings = CpuMoeConfig(dict(enabled=True, cpuinfer_threads=int(__import__("os").environ["CPU_THREADS"]),
                             threadpool_count=1, numa_nodes=[1], host_weight_numa_node=1))
affinity = plan_cpu_moe_affinity(settings)
print("[env] shared NZ affinity: " + repr(affinity))

native_files = [
    repo / "vllm_ascend" / ("vllm_ascend_C" + __import__("sysconfig").get_config_var("EXT_SUFFIX")),
    repo / "vllm_ascend/_cann_ops_custom/vendors/custom_transformer/op_api/lib/libcust_opapi.so",
    cpu_build / "cpu_moe_compute/transfer/lib/libcpu_moe_mapped_combine_dispatch.so",
    cpu_build / "cpu_moe_compute/transfer/lib/libcpu_moe_mapped_combine.so",
]
import ctypes
for library in native_files:
    if not library.is_file():
        raise SystemExit(f"[env] ERROR: missing native artifact: {library}")
    ctypes.CDLL(str(library))
print("[env] Ascend/CANN/mapped-combine artifacts: loadable")
PY

export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
export ASCEND_CONNECT_TIMEOUT=10000
export ASCEND_TRANSFER_TIMEOUT=10000
export VLLM_ENGINE_READY_TIMEOUT_S=10000
export VLLM_RPC_TIMEOUT=3600000
export VLLM_EXECUTE_MODEL_TIMEOUT_SECONDS=30000
export ASCEND_RT_VISIBLE_DEVICES=$CARDS
export VLLM_USE_V2_MODEL_RUNNER=1
export VLLM_TORCH_PROFILER_DIR=$PROF_RAW_DIR
export VLLM_SERVER_DEV_MODE=1

NDE="${NUM_DEVICE_EXPERTS:-84}"

COMPILATION_CONFIG=$(cat <<JSON
{
    "mode": 0,
    "cudagraph_mode": "FULL_DECODE_ONLY",
    "cudagraph_capture_sizes": [1, 2, 4, 16, 48]
}
JSON
)

SPECULATIVE_CONFIG=$(cat <<JSON
{
    "method": "dspark",
    "num_speculative_tokens": ${NUM_SPECULATIVE_TOKENS:-1},
    "enforce_eager": true,
    "enable_adaptive_verification": false
}
JSON
)

ENGRAM_CONFIG='{"cpu_offload":true,"dp_shared_memory":false}'

ADDITIONAL_CONFIG=$(cat <<JSON
{
    "enable_cpu_binding": false,
    "expert_offload_config": {
        "enabled": true,
        "num_device_experts": $NDE,
        "cpu_moe": {
            "enabled": true,
            "max_num_tokens": ${MAX_NUM_TOKENS:-48},
            "native_dispatch_dma_cpu": ${DMA_CPU:-125},
            "host_weight_numa_node": 1,
            "balance_max_transfers": 32,
            "balance_npu_fixed_us": 200.0,
            "cpuinfer_threads": $CPU_THREADS,
            "threadpool_count": 1,
            "numa_nodes": [1],
            "lrc_enabled": false,
            "prefetch_enabled": false
        }
    }
}
JSON
)

python3 -B -P - "$ADDITIONAL_CONFIG" "$PROF_RAW_DIR" "$MODEL_PATH" <<'CONFIG_CHECK'
import json
from pathlib import Path
import sys
from vllm_ascend.ascend_config import ExpertOffloadConfig
config = json.loads(sys.argv[1])
ExpertOffloadConfig(config["expert_offload_config"])
model = Path(sys.argv[3])
if not (model / "config.json").is_file() or not any(model.glob("*.safetensors")):
    raise SystemExit(f"[env] ERROR: incomplete checkpoint: {model}")
Path(sys.argv[2], "additional_config.json").write_text(json.dumps(config, indent=2) + "\n")
print("[env] config validated; CPU and DMA share finalized NZ owners")
CONFIG_CHECK
if [[ ${CPU_MOE_CHECK_ONLY:-0} == 1 ]]; then
  echo "[env] CHECK ONLY passed; model not loaded. Config: $PROF_RAW_DIR/additional_config.json"
  exit 0
fi

if ! ulimit -l unlimited 2>/dev/null; then
  echo "[env] memlock limit remains $(ulimit -l) KiB (container hard limit)"
fi
exec numactl --cpunodebind=1 --preferred=1 vllm serve "$MODEL_PATH" \
  --host 0.0.0.0 \
  --port "$PORT" \
  --served-model-name "$SERVED_NAME" \
  --data-parallel-size 1 \
  --tensor-parallel-size 1 \
  --pipeline-parallel-size 1 \
  --prefill-context-parallel-size 1 \
  --decode-context-parallel-size 1 \
  --seed 1024 \
  --max-num-seqs "$MAX_SEQS" \
  --max-model-len 267000 \
  --trust-remote-code \
  --gpu-memory-utilization "$GPU_MEM" \
  --quantization deepseek_v4_fp8 \
  --tool-call-parser deepseek_v41 \
  --enable-auto-tool-choice \
  --reasoning-parser deepseek_v41 \
  --aggregate-engine-logging \
  --api-server-count 1 \
  --safetensors-load-strategy lazy \
  --block-size 128 \
  --compilation-config "$COMPILATION_CONFIG" \
  --speculative-config "$SPECULATIVE_CONFIG" \
  --engram-config "$ENGRAM_CONFIG" \
  --shutdown-timeout 60 \
  --additional-config "$ADDITIONAL_CONFIG"
