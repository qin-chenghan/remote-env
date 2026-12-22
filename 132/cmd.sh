#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读探测。已装 vllm_ascend vs fork 的关系、vllm RoutedExperts 属性、可复用产物。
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
  echo "### script: 132 fork vs 已装 vllm_ascend 关系 / vllm 属性 / 可复用产物"
  echo

  echo "== 1. 已装 vllm_ascend 版本/来源 =="
  timeout 15 docker exec cpu_moe bash -lc '
    P=/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend
    cat $P/_version.py 2>/dev/null | head -30
    echo "-- build_info --"; cat $P/_build_info.py 2>/dev/null
    echo "-- installed package dirs --"; ls $P/distributed $P/ops 2>/dev/null | head -40
    echo "-- installed has expert_offload --"; ls $P/expert_offload 2>/dev/null | head -20
  ' 2>&1 | head -80

  echo
  echo "== 2. fork 基底与已装版对比（文件 hash / diff） =="
  timeout 20 docker exec cpu_moe bash -lc '
    P=/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend
    F=/home/qch/moe-offload/vllm-ascend/vllm_ascend
    echo "-- fork git base --"
    git -C /home/qch/moe-offload/vllm-ascend log --oneline -25 | tail -12
    echo "-- models/deepseek_v41 diff (installed vs fork) --"
    diff -rq $P/models/deepseek_v41 $F/models/deepseek_v41 2>&1 | grep -v __pycache__ | head -20
    echo "-- key files hash compare --"
    for rel in platform.py utils.py ascend_config.py ops/fused_moe/routed_experts.py quantization/configs/fp8_config.py quantization/methods/w4a8/w4a8_mxfp4.py models/deepseek_v4/model.py; do
      a=$(sha256sum $P/$rel 2>/dev/null | cut -c1-16)
      b=$(sha256sum $F/$rel 2>/dev/null | cut -c1-16)
      echo "$rel installed=$a fork=$b $([ "$a" = "$b" ] && echo SAME || echo DIFF)"
    done
    echo "-- fork dirs --"; ls $F | head -40
    echo "-- fork has mrv2_utils/dflash_topm_state? --"; ls $F/mrv2_utils.py $F/dflash_topm_state.py $F/spec_decode $F/eplb 2>&1
  ' 2>&1 | head -80

  echo
  echo "== 3. vllm 0.30 RoutedExperts 属性（activation / swiglu_limit / layer_name / apply_router_weight_on_input） =="
  timeout 30 docker exec cpu_moe bash -lc '
    python3 - <<"PY" 2>&1 | tail -60
import inspect
import vllm.model_executor.layers.fused_moe.routed_experts as re_mod
src = inspect.getsource(re_mod)
print("has self.activation:", "self.activation" in src)
print("has self.layer_name:", "self.layer_name" in src)
print("has self.local_num_experts:", "self.local_num_experts" in src)
print("has self.apply_router_weight_on_input:", "apply_router_weight_on_input" in src)
print("has swiglu_limit:", "swiglu_limit" in src)
for line in src.splitlines():
    if "activation" in line and ("self." in line or "def " in line or "=" in line):
        print("  |", line.strip()[:140])
print("--- moe_config ---")
from vllm.model_executor.layers.fused_moe.config import FusedMoEConfig
print([f for f in dir(FusedMoEConfig) if not f.startswith("_")])
PY
  ' 2>&1 | head -100

  echo
  echo "== 4. 已装 vllm_ascend_C.so 的 V4.1 ops / fork csrc ops 对比 =="
  timeout 15 docker exec cpu_moe bash -lc '
    P=/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend
    echo "-- installed so --"; ls -la $P/vllm_ascend_C*.so 2>&1
    strings $P/vllm_ascend_C*.so 2>/dev/null | grep -E "^(npu_hc_pre_v3|npu_hc_post|kv_compress_epilog_v2|npu_quant_lightning_indexer_v3|npu_quant_sparse_lightning_indexer_metadata)$" | sort -u | head -20
    echo "-- fork csrc ops --"
    grep -oE "m.def\(\"[a-zA-Z0-9_]+\"" /home/qch/moe-offload/vllm-ascend/csrc/torch_binding.cpp | sort -u | head -40
    echo "-- installed _cann_ops_custom --"
    find $P/_cann_ops_custom/vendors/custom_transformer -maxdepth 3 -type f | head -20
    ls -la $P/_cann_ops_custom/vendors/custom_transformer/op_api/lib 2>&1
    echo "-- fork _cann_ops_custom --"
    find /home/qch/moe-offload/vllm-ascend/vllm_ascend/_cann_ops_custom -maxdepth 3 | head -10
  ' 2>&1 | head -80

  echo
  echo "== 5. fork utils.py _CUSTOM_OP_BASE_DIR 与 vllm 版本判断 =="
  sed -n 80,100p /home/qch/moe-offload/vllm-ascend/vllm_ascend/utils.py 2>&1
  echo "-- fork gitignore --"
  cat /home/qch/moe-offload/vllm-ascend/.gitignore 2>/dev/null | head -40
  echo "-- fork vllm_version_is --"
  sed -n 800,825p /home/qch/moe-offload/vllm-ascend/vllm_ascend/utils.py 2>&1

  echo
  echo "== 6. cmake VERSION_EQUAL 对 2.10.0+cpu 的行为 =="
  timeout 10 docker exec cpu_moe bash -lc '
    cat > /tmp/t.cmake <<"EOF"
set(TORCH_VERSION "2.10.0+cpu")
if(NOT ${TORCH_VERSION} VERSION_EQUAL "2.10.0")
  message(STATUS "MISMATCH")
else()
  message(STATUS "MATCH")
endif()
EOF
    cmake -P /tmp/t.cmake 2>&1 | tail -3
    rm -f /tmp/t.cmake
    echo "-- torch.__version__ --"
    python3 -c "import torch; print(repr(torch.__version__))"
  ' 2>&1 | head -20

  echo
  echo "== 7. fork 模型层里 V4.1 对 expert_offload 的依赖点 =="
  cd /home/qch/moe-offload/vllm-ascend 2>/dev/null || cd /data/l00955465/cpu_moe/vllm-ascend
  grep -rn "deepseek_v4\|DeepseekV4MoE" vllm_ascend/distributed/expert_transfer/ 2>/dev/null | head -20
  echo "-- v41 model.py 中 routed experts / FusedMoEFactory 调用 --"
  grep -n "FusedMoEFactory(\|self.experts =\|self.gate =\|\.activation\|swiglu_limit" vllm_ascend/models/deepseek_v41/model.py 2>/dev/null | head -20

  echo
  echo "### 完成：fork/已装对比探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
