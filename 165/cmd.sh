#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。为新建 v0.23.0 容器做准备，摸清现有容器的启动参数和宿主机条件：
#   1) 现有 vllm-deepseek / sglang-serve-new 的 docker 参数（设备、挂载、shm、权限、网络）与环境变量；
#   2) 模型文件在宿主上的路径、大小与量化配置；
#   3) 设备节点、/dev/shm 大小、IP 与 hostname；
#   4) 用新镜像起一个临时容器（跑完即删），确认能看到 NPU、torch_npu 可用。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

IMAGE=quay.io/ascend/vllm-ascend:v0.23.0-openeuler

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 新建 v0.23.0 容器前的只读确认"

  echo
  echo "== 1. 现有容器的启动参数 =="
  for c in vllm-deepseek sglang-serve-new; do
    echo "-- $c --"
    docker inspect "$c" --format '{{json .HostConfig}}' 2>/dev/null | python3 -c "
import json,sys
d=json.load(sys.stdin)
for k in ('Binds','DeviceRequests','Devices','ShmSize','Privileged','NetworkMode','IpcMode','PidMode','Ulimits','CapAdd','SecurityOpt'):
    v=d.get(k)
    if v: print(f'  {k} = {json.dumps(v, ensure_ascii=False)[:500]}')
" 2>/dev/null
    echo "  -- 关键环境变量 --"
    docker inspect "$c" --format '{{json .Config.Env}}' 2>/dev/null | python3 -c "
import json,sys
for e in json.load(sys.stdin) or []:
    if any(k in e for k in ('ASCEND','HCCL','PYTHONPATH','VLLM','SGLANG','LD_LIBRARY','ATB')): print('   ', e[:150])
" 2>/dev/null | head -12
  done

  echo
  echo "== 2. 模型 =="
  M=/home/AgentDemo/Qwen/Qwen3-32B-W8A8
  ls -d "$M" 2>/dev/null && du -sh "$M" 2>/dev/null
  python3 -c "
import json
d=json.load(open('$M/config.json'))
for k in ('architectures','torch_dtype','quantization_config','compression_config','num_hidden_layers','num_attention_heads','num_key_value_heads','max_position_embeddings'):
    if k in d: print(f'{k} = {json.dumps(d[k], ensure_ascii=False)[:180]}')
" 2>/dev/null

  echo
  echo "== 3. 设备与共享内存 =="
  ls /dev/davinci* /dev/davinci_manager /dev/devmm_svm /dev/hisi_hdc 2>/dev/null | tr '\n' ' '; echo
  df -h /dev/shm | tail -1
  echo "-- IP --"; hostname -I

  echo
  echo "== 4. 用新镜像起临时容器，确认能看到 NPU（跑完即删）=="
  timeout 420 docker run --rm \
    --device=/dev/davinci0 --device=/dev/davinci1 --device=/dev/davinci2 --device=/dev/davinci3 \
    --device=/dev/davinci_manager --device=/dev/devmm_svm --device=/dev/hisi_hdc \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
    -v /usr/local/sbin:/usr/local/sbin:ro \
    "$IMAGE" bash -lc '
      python3 -c "
import torch, torch_npu
print(\"torch\", torch.__version__)
print(\"torch_npu\", torch_npu.__version__)
print(\"device_count\", torch.npu.device_count())
for i in range(torch.npu.device_count()):
    print(\" dev\", i, torch.npu.get_device_name(i))
" 2>&1 | tail -12
      echo "-- npu-smi --"
      npu-smi info 2>&1 | head -5
    ' 2>&1 | tail -24

  echo
  echo "### 完成：只读确认。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
