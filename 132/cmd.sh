#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读探测（写入仅限 /home/qch 下的临时测试文件，不落库）。
#   V4.1 适配前置：vllm 版本/支持、dspark n_predict 校验、量化名选择、fork 导入与构建条件。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 V4.1 适配前置只读探测"
  echo

  echo "== 1. 容器内 vllm / vllm_ascend 版本与 V4.1 模块 =="
  timeout 30 docker exec cpu_moe bash -lc '
    python3 - <<"PY"
import vllm, os, glob
print("vllm", vllm.__version__, os.path.dirname(vllm.__file__))
import importlib.util
for m in ("vllm.models.deepseek_v41", "vllm.models.deepseek_v41.common.engram", "vllm.models.deepseek_v4"):
    s = importlib.util.find_spec(m)
    print(m, "->", s.origin if s else None)
import vllm_ascend
p = os.path.dirname(vllm_ascend.__file__)
print("vllm_ascend dir:", p)
print("has distributed/expert_transfer:", os.path.isdir(os.path.join(p, "distributed/expert_transfer")))
print("vllm_ascend_C:", glob.glob(os.path.join(p, "vllm_ascend_C*.so")))
print("_cann_ops_custom:", os.path.isdir(os.path.join(p, "_cann_ops_custom")))
PY
  ' 2>&1 | tail -20

  echo
  echo "== 2. vllm speculative n_predict 校验（找 num_speculative_tokens / n_predict 规则） =="
  timeout 20 docker exec cpu_moe bash -lc '
    grep -rn "must be divisible by n_predict" -B12 -A6 /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py 2>/dev/null | head -40
    echo "-- dspark / n_predict in speculative.py --"
    grep -n "n_predict" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py 2>/dev/null | head -30
  ' 2>&1 | head -80

  echo
  echo "== 3. 量化名 deepseek_v4_fp8 如何被选中 =="
  timeout 20 docker exec cpu_moe bash -lc '
    grep -rn "deepseek_v4_fp8\|DeepseekV4FP8Config" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/model_executor/layers/quantization/*.py /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/models/deepseek_v41/*.py /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/models/deepseek_v4*.py 2>/dev/null | head -20
    echo "-- override_quantization_method in vllm --"
    grep -rn "def override_quantization_method" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/model_executor/layers/quantization/ 2>/dev/null | head -10
  ' 2>&1 | head -40

  echo
  echo "== 4. fork vllm-ascend 在容器内能否导入（PYTHONPATH 指向 /home/qch/moe-offload/vllm-ascend） =="
  timeout 60 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    PYTHONPATH=$PWD python3 - <<"PY" 2>&1 | tail -20
import vllm_ascend
print("vllm_ascend from:", vllm_ascend.__file__)
from vllm_ascend.utils import is_deepseek_v41
print("is_deepseek_v41:", is_deepseek_v41({"model_type": "deepseek_v41"}))
try:
    from vllm_ascend.models.deepseek_v41.model import DeepseekV41MoE
    print("DeepseekV41MoE import OK")
except Exception as e:
    print("DeepseekV41MoE import ERR:", type(e).__name__, e)
try:
    from vllm_ascend.distributed.expert_transfer import cpu_moe
    print("expert_transfer.cpu_moe import OK")
except Exception as e:
    print("cpu_moe import ERR:", type(e).__name__, e)
PY
  ' 2>&1 | tail -25

  echo
  echo "== 5. fork 构建条件（CMakeLists 目标 / catlass / 工具链） =="
  timeout 15 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    echo "-- git submodule --"; ls csrc/third_party/catlass 2>&1 | head -3
    echo "-- CMakeLists 目标 --"; grep -n "add_library\|add_subdirectory\|vllm_ascend_C\|catlass\|FETCHCONTENT\|install" CMakeLists.txt 2>/dev/null | head -30
    echo "-- cmake/g++ --"; cmake --version 2>&1 | head -1; g++ --version 2>&1 | head -1
    echo "-- disk /home/qch --"; df -h /home/qch 2>&1 | tail -1
  ' 2>&1 | head -40

  echo
  echo "== 6. fork 里 csrc 目录结构（构建需要） =="
  ls /home/qch/moe-offload/vllm-ascend/csrc 2>&1 | head -30
  ls /home/qch/moe-offload/vllm-ascend/vllm_ascend 2>&1 | head -30
  ls /home/qch/moe-offload/vllm-ascend/vllm_ascend/_cann_ops_custom 2>&1 | head -5

  echo
  echo "== 7. fork vllm-ascend 中与 V4.1 相关的 gate/activation/router 属性 =="
  timeout 15 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    grep -n "activation" vllm_ascend/ops/fused_moe/routed_experts.py | head -10
    grep -n "swiglu_limit" vllm_ascend/ops/fused_moe/routed_experts.py vllm_ascend/models/deepseek_v41/model.py | head -10
    grep -n "def forward" vllm_ascend/models/deepseek_v41/model.py | head -10
  ' 2>&1 | head -30

  echo
  echo "### 完成：V4.1 适配前置探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
