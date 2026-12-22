#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。为 V4.1 适配收集：1017 完整 config、容器 vllm dspark 校验、构建条件、fork 仓状态。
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
  echo "### script: 132 只读收集 V4.1 适配信息"
  echo

  echo "== 1. /home/qch/moe-offload 两个 fork 仓 =="
  ls -la /home/qch/moe-offload 2>&1 | head -10
  for d in vllm-ascend cpu_moe_compute; do
    if [ -d "/home/qch/moe-offload/$d/.git" ]; then
      echo "-- $d --"
      git -C "/home/qch/moe-offload/$d" log --oneline -1 2>&1
      git -C "/home/qch/moe-offload/$d" branch --show-current 2>&1
      git -C "/home/qch/moe-offload/$d" remote -v 2>&1 | head -4
    else
      echo "-- $d: 不存在 --"
    fi
  done

  echo
  echo "== 2. 1017 config.json 全文（text_config 等） =="
  cat /data/weights/DeepSeek-V4.1-Flash-1017/config.json 2>&1 | head -200

  echo
  echo "== 3. 容器 cpu_moe 内 vllm dspark 校验（n_predict） =="
  timeout 20 docker exec cpu_moe bash -lc '
    python3 - <<"PY"
import vllm, inspect, os
print("vllm file:", vllm.__file__)
PY
    grep -rn "must be divisible by n_predict\|n_predict" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/speculative.py 2>/dev/null | head -20
    echo "-- vllm_ascend 安装包版本/来源 --"
    python3 - <<"PY"
import importlib.util
s = importlib.util.find_spec("vllm_ascend")
print("vllm_ascend:", s.origin if s else None)
import vllm_ascend, os
p = os.path.dirname(vllm_ascend.__file__)
print("has distributed/expert_transfer:", os.path.isdir(os.path.join(p, "distributed/expert_transfer")))
print("has models/deepseek_v41:", os.path.isdir(os.path.join(p, "models/deepseek_v41")))
import glob
print("so files:", glob.glob(os.path.join(p, "*.so"))[:10])
PY
  ' 2>&1 | head -60

  echo
  echo "== 4. 容器构建条件 =="
  timeout 20 docker exec cpu_moe bash -lc '
    echo "ASCEND_HOME_PATH=$ASCEND_HOME_PATH"
    echo "ASCEND_TOOLKIT_HOME=$ASCEND_TOOLKIT_HOME"
    ls -d /usr/local/Ascend/ascend-toolkit/latest /usr/local/Ascend/cann-9.2.0 2>&1 | head -5
    python3 -c "import torch, torch_npu, sys; print(\"torch\", torch.__version__); print(\"torch_npu\", torch_npu.__version__); print(\"python\", sys.version.split()[0])" 2>&1 | head -5
    for m in pybind11 scikit_build_core setuptools wheel ninja; do python3 -c "import importlib.util; print(\"$m\", bool(importlib.util.find_spec(\"$m\")))" 2>&1; done
    echo "-- headers/libs --"
    ls /usr/include/hwloc.h /usr/include/numa.h /usr/include/numaif.h 2>&1
    echo "-- torch_npu include --"
    python3 -c "import torch_npu, os; print(os.path.dirname(torch_npu.__file__))" 2>&1
    ls /usr/local/python3.11.10/lib/python3.11/site-packages/torch_npu/include 2>&1 | head -5
    echo "-- /vllm-workspace --"
    ls -la /vllm-workspace 2>&1 | head -10
    ls /vllm-workspace/vllm 2>&1 | head -10
  ' 2>&1 | head -60

  echo
  echo "== 5. 参考构建产物（/data/l00955465/cpu_moe/vllm-ascend） =="
  ls /data/l00955465/cpu_moe/vllm-ascend/vllm_ascend/*.so 2>&1 | head -10
  ls /data/l00955465/cpu_moe/vllm-ascend/vllm_ascend/_cann_ops_custom/vendors/custom_transformer/op_api/lib 2>&1 | head -10
  echo "-- 153 栈 cpu_moe_compute 包 --"
  ls /data/l00955465/cpu_moe/work/native-current-v2/backend/package/cpu_moe_compute 2>&1 | head -20
  ls /data/l00955465/cpu_moe/work/native-current-v2/backend/package/cpu_moe_compute/transfer/lib 2>&1 | head -10

  echo
  echo "== 6. 容器内已装 vllm_ascend 与 fork 的差异（expert_offload_config 关键行） =="
  timeout 10 docker exec cpu_moe bash -lc '
    grep -n "deepseek_v4\|deepseek_v41\|model_type" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend/distributed/expert_transfer/expert_offload_config.py 2>/dev/null | head -20
    ls /usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend/distributed/expert_transfer 2>/dev/null | head -20
  ' 2>&1 | head -40

  echo
  echo "### 完成：V4.1 适配信息收集"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
