#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读探测 V4.1 适配/构建所需细节（vllm 属性、dspark 规则、构建依赖）。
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
  echo "### script: 132 V4.1 适配/构建细节只读探测"
  echo

  echo "== 1. vllm 0.30.0 dspark n_predict 校验规则 =="
  timeout 20 docker exec cpu_moe bash -lc '
    grep -rn "must be divisible by n_predict\|divisible by n_predict\|n_predict" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py 2>/dev/null | grep -n "divisible" | head -5
    grep -rn "divisible" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py 2>/dev/null | head -10
    echo "-- context --"
    grep -n "n_predict" -B3 -A3 /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py | grep -B3 -A3 "divisible\|% n_predict\|num_speculative_tokens %" | head -30
    echo "-- dspark block --"
    grep -n "dspark" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py | head -20
  ' 2>&1 | head -60

  echo
  echo "== 2. vllm RoutedExperts / FusedMoEConfig 关键属性 =="
  timeout 30 docker exec cpu_moe bash -lc '
    python3 - <<"PY" 2>&1 | tail -30
import inspect
from vllm.model_executor.layers.fused_moe.config import FusedMoEConfig
print("FusedMoEConfig fields:", [f for f in dir(FusedMoEConfig) if not f.startswith("_")][:80])
import vllm.model_executor.layers.fused_moe.routed_experts as re_mod
src = inspect.getsource(re_mod)
for kw in ("self.activation", "swiglu_limit", "apply_router_weight_on_input", "local_num_experts", "layer_name"):
    print(kw, "in RoutedExperts source:", kw in src)
print("---")
from vllm.model_executor.layers.fused_moe import RoutedExperts
print("RoutedExperts has activation:", hasattr(RoutedExperts, "activation"))
print("source head:")
print("\n".join(src.splitlines()[:80]))
PY
  ' 2>&1 | head -120

  echo
  echo "== 3. 已安装 vllm_ascend 版本信息与目录 =="
  timeout 15 docker exec cpu_moe bash -lc '
    P=/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend
    ls $P | head -40
    echo "-- _version/_build_info --"
    cat $P/_version.py 2>/dev/null | head -10
    cat $P/_build_info.py 2>/dev/null | head -10
    echo "-- distributed --"
    ls $P/distributed 2>/dev/null | head -20
    echo "-- _cann_ops_custom --"
    find $P/_cann_ops_custom -maxdepth 4 2>/dev/null | head -20
  ' 2>&1 | head -80

  echo
  echo "== 4. 构建依赖（容器内） =="
  timeout 15 docker exec cpu_moe bash -lc '
    echo "pkg-config: $(command -v pkg-config || echo none)"
    pkg-config --libs hwloc 2>&1 | head -2
    pkg-config --libs numa 2>&1 | head -2
    python3 -m pybind11 --cmakedir 2>&1 | head -2
    python3 -c "import torch; print(\"torch cmake prefix:\", torch.utils.cmake_prefix_path)" 2>&1 | head -3
    ls /usr/local/Ascend/cann-9.2.0/lib64/libopapi.so /usr/local/Ascend/cann-9.2.0/include/acl/acl.h 2>&1
    ls /usr/local/Ascend/ascend-toolkit/latest/tools/tikcpp/ascendc_kernel_cmake 2>&1 | head -3
    ls /usr/local/Ascend/cann-9.2.0/tools/tikcpp/ascendc_kernel_cmake 2>&1 | head -3
    ls /usr/local/Ascend/cann-9.2.0/compiler/tikcpp/ascendc_kernel_cmake 2>&1 | head -3
    echo "-- catlass --"
    ls /home/qch/moe-offload/vllm-ascend/csrc/third_party/catlass 2>&1 | head -5
    echo "-- disk --"
    df -h /home/qch /tmp 2>&1 | tail -3
  ' 2>&1 | head -50

  echo
  echo "== 5. fork 中 _version 引用 / _cann_ops_custom 引用 =="
  timeout 10 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    grep -rn "_version" vllm_ascend/*.py vllm_ascend/**/*.py 2>/dev/null | head -10
    ls -la vllm_ascend/_cann_ops_custom 2>&1
    grep -rn "cust_opapi\|_cann_ops_custom" vllm_ascend/*.py | head -10
    echo "-- vllm_ascend_C ops used by v41 path? --"
    grep -rn "torch.ops._C_ascend" vllm_ascend/models/deepseek_v41/ vllm_ascend/ops/activation.py 2>/dev/null | head -10
  ' 2>&1 | head -40

  echo
  echo "== 6. 1017 权重文件列表（只读，head） =="
  ls -la /data/weights/DeepSeek-V4.1-Flash-1017 2>&1 | head -20
  ls /data/weights/DeepSeek-V4.1-Flash-1017/*.safetensors 2>/dev/null | head -3
  ls /data/weights/DeepSeek-V4.1-Flash-1017/*.safetensors 2>/dev/null | wc -l

  echo
  echo "### 完成：V4.1 适配/构建细节探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
