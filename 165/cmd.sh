#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。建一个长期容器并启动 vLLM，为负载采集做准备。
#   1) 建容器 165-vllm023（参数照搬 vllm-deepseek 的可用组合，挂 /home/AgentDemo → /model）；
#   2) 容器内启动 vLLM 服务（参数对齐 32 基线，量化走 modelslim 自动识别）；
#   3) 等 /health 就绪，记录服务日志；
#   4) 打印 vLLM 版本、平台、启动参数，供核对。
#   只新增一个容器；不碰 vllm-deepseek / sglang 等现有容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-165-vllm023}"
IMAGE=quay.io/ascend/vllm-ascend:v0.23.0-openeuler
PORT="${PORT:-8848}"
VISIBLE="${VISIBLE:-0,1,2,3}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 建容器并启动 vLLM 0.23.0（写入：新增一个容器）"

  echo
  echo "== 0. 前置 =="
  if docker ps -a --format '{{.Names}}' | grep -qx "$CT"; then
    echo "容器 $CT 已存在，先停掉重建"
    docker rm -f "$CT" >/dev/null 2>&1 || true
  fi
  if ss -ltn 2>/dev/null | grep -q ":${PORT} "; then
    echo "端口 $PORT 已被占用，中止"; exit 2
  fi
  timeout 20 npu-smi info 2>&1 | grep -E "^\| [0-3] " | head -4

  echo
  echo "== 1. 建容器 =="
  docker run -d --name "$CT" \
    --privileged --network=host --ipc=host \
    --security-opt label=disable \
    --shm-size=64g \
    -e ASCEND_RT_VISIBLE_DEVICES="$VISIBLE" \
    -e HCCL_CONNECT_TIMEOUT=600 -e HCCL_EXEC_TIMEOUT=1800 \
    -v /home:/home \
    -v /home/AgentDemo:/model \
    -v /usr/local/sbin:/usr/local/sbin:ro \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
    -v /usr/local/Ascend/add-ons:/usr/local/Ascend/add-ons:ro \
    --device=/dev/davinci0 --device=/dev/davinci1 --device=/dev/davinci2 --device=/dev/davinci3 \
    --device=/dev/davinci4 --device=/dev/davinci5 --device=/dev/davinci6 --device=/dev/davinci7 \
    --device=/dev/davinci_manager --device=/dev/devmm_svm --device=/dev/hisi_hdc \
    "$IMAGE" \
    bash -lc 'source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null; exec sleep infinity'
  echo "容器已建：$CT"

  echo
  echo "== 2. 确认容器内可见设备 =="
  docker exec "$CT" bash -lc 'python3 -c "
import torch, torch_npu
print(\"device_count\", torch.npu.device_count())"' 2>&1 | tail -3

  echo
  echo "== 3. 启动 vLLM =="
  docker exec -d "$CT" bash -lc 'source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null; bash /home/qch/tools/remote-env/165/pmu/run_vllm.sh'
  echo "已后台启动，日志在容器内 /home/qch/vllm_serve.log"

  echo
  echo "== 4. 等就绪（最多 15 分钟）=="
  elapsed=0
  while (( elapsed < 900 )); do
    code=$(docker exec "$CT" python3 -c "
import urllib.request
try:
    print(urllib.request.urlopen('http://127.0.0.1:${PORT}/health', timeout=3).status)
except Exception as e:
    print('x')
" 2>/dev/null)
    if [ "$code" = "200" ]; then echo "服务就绪（${elapsed}s）"; break; fi
    sleep 15; elapsed=$((elapsed+15))
    if (( elapsed % 120 == 0 )); then echo "  ${elapsed}s ..."; fi
  done

  echo
  echo "== 5. 服务日志尾部 =="
  docker exec "$CT" bash -lc 'tail -25 /home/qch/vllm_serve.log' 2>&1 | cut -c1-200

  echo
  echo "== 6. 版本与启动参数 =="
  docker exec "$CT" bash -lc 'grep -m1 "non-default args" /home/qch/vllm_serve.log' 2>&1 | cut -c1-900
  docker exec "$CT" python3 -c "
import importlib.metadata as md
for n in ('vllm','vllm-ascend','torch','torch-npu','transformers'):
    try: print(f'{n:14s}', md.version(n))
    except Exception: print(f'{n:14s} MISSING')
" 2>&1 | tail -6

  echo
  echo "### 完成：容器 $CT 已建，服务状态见上。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
