#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（临时容器跑完即删）。
#   上一轮临时容器看不到 NPU（device_count=0，dcmi 报设备被占用）。原因很可能是没照搬
#   现有容器的 privileged / host 网络 / 完整设备列表 / ASCEND_RT_VISIBLE_DEVICES。
#   1) 查清模型的量化方式（config 里没有 quantization_config，看目录内文件与权重类型）；
#   2) 用与 vllm-deepseek 完全一致的参数起临时容器，确认能看到 8 张卡；
#   3) 确认容器内 vllm 能否 import 并识别 ascend 平台。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

IMAGE=quay.io/ascend/vllm-ascend:v0.23.0-openeuler
M=/home/AgentDemo/Qwen/Qwen3-32B-W8A8

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 模型量化方式 + 新镜像能否看到 NPU（只读）"

  echo
  echo "== 1. 模型的量化方式 =="
  echo "-- 目录内文件（前 25 个）--"
  ls -la "$M" 2>/dev/null | head -25
  echo "-- config.json 里的量化相关字段 --"
  python3 - "$M/config.json" <<'PY' 2>&1
import json, sys
d = json.load(open(sys.argv[1]))
keys = [k for k in d if any(w in k.lower() for w in ("quant", "compress", "scale", "int", "fp8", "w8", "a8"))]
if not keys: print("(config.json 无量化相关字段)")
for k in keys: print(f"{k} = {json.dumps(d[k], ensure_ascii=False)[:300]}")
PY
  echo "-- 权重文件名（看是否带 quant/scale/int8 字样）--"
  ls "$M" 2>/dev/null | grep -iE "safetensors|bin" | head -6
  echo "-- 权重文件总量与单个大小 --"
  du -sh "$M" 2>/dev/null
  ls -la "$M"/*.safetensors 2>/dev/null | head -3 | awk '{printf "  %.2f GB  %s\n", $5/1e9, $NF}'
  echo "-- 是否有 quantization_config.json 之类的旁挂文件 --"
  find "$M" -maxdepth 1 -iname "*quant*" -o -maxdepth 1 -iname "*scale*" 2>/dev/null | head

  echo
  echo "== 2. 新镜像 + vllm-deepseek 同参数，能否看到 8 张卡 =="
  timeout 420 docker run --rm \
    --privileged \
    --network=host --ipc=host \
    --security-opt label=disable \
    --shm-size=64g \
    -e ASCEND_RT_VISIBLE_DEVICES=0,1,2,3 \
    -e HCCL_CONNECT_TIMEOUT=600 -e HCCL_EXEC_TIMEOUT=1800 \
    -v /home/AgentDemo/:/model \
    -v /usr/local/sbin:/usr/local/sbin:ro \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
    -v /usr/local/Ascend/add-ons:/usr/local/Ascend/add-ons:ro \
    "$IMAGE" bash -lc '
      echo "-- npu-smi --"
      npu-smi info 2>&1 | head -12
      echo "-- torch_npu --"
      python3 -c "
import torch, torch_npu
print(\"torch\", torch.__version__, \"torch_npu\", torch_npu.__version__)
print(\"device_count\", torch.npu.device_count())
for i in range(torch.npu.device_count()):
    print(\" dev\", i, torch.npu.get_device_name(i))
" 2>&1 | tail -10
      echo "-- vllm 平台识别 --"
      python3 -c "
import vllm
print(\"vllm\", vllm.__version__)
from vllm.platforms import current_platform
print(\"platform\", type(current_platform).__name__)
print(\"device_type\", getattr(current_platform, \"device_type\", \"?\"))
" 2>&1 | tail -8
      echo "-- 容器内 CANN --"
      ls -d /usr/local/Ascend/cann-* /usr/local/Ascend/ascend-toolkit/*/ 2>/dev/null | head -4
    ' 2>&1 | tail -40

  echo
  echo "### 完成：只读。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
