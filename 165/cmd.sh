#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。165 vLLM-ascend 环境摸底（为 32 天数 vs 165 昇腾 host 负载对比做前置确认）：
#   1) vllm-deepseek 容器内 vllm / vllm-ascend / torch / torch_npu / transformers 版本与 Python；
#   2) 该容器内 Qwen3-32B-W8A8 的量化配置与 vLLM 实际选到的 quant method；
#   3) perf 是否可在容器内使用、perf_event_paranoid 与 PMU 访问；
#   4) 本地已有的 vllm-ascend 镜像清单（哪些可免拉取直接用）。
# 不起服务、不占 NPU、不装包、不改任何文件。docker exec 只跑只读命令。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-vllm-deepseek}"
MODEL="${MODEL:-/home/AgentDemo/Qwen/Qwen3-32B-W8A8}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 vLLM-ascend 环境摸底（只读；容器 ${CT}）"

  echo
  echo "== 0. 容器状态 =="
  docker ps -a --filter "name=$CT" --format '{{.Names}}\t{{.Image}}\t{{.Status}}'
  docker inspect --format 'Image={{.Config.Image}}' "$CT"
  docker inspect --format 'Privileged={{.HostConfig.Privileged}} Runtime={{.HostConfig.Runtime}}' "$CT"
  docker inspect --format 'Entrypoint={{json .Config.Entrypoint}} Cmd={{json .Config.Cmd}}' "$CT"
  echo "-- mounts --"
  docker inspect --format '{{range .Mounts}}{{.Source}} -> {{.Destination}} rw={{.RW}}{{"\n"}}{{end}}' "$CT"
  echo "-- device counts (davinci / devmm_svm / hisi_hdc) --"
  docker inspect --format '{{range .HostConfig.Devices}}{{.PathOnHost}}{{"\n"}}{{end}}' "$CT" \
    | awk '{n[$0]++} END{for(k in n) print n[k], k}' | sort -k2

  echo
  echo "== 1. 容器内版本 =="
  docker exec "$CT" bash -lc '
    python3 -V
    python3 - <<"PY"
import importlib.metadata as md
for name in ("vllm", "vllm-ascend", "torch", "torch-npu", "torchvision", "transformers",
             "numpy", "triton", "triton-ascend", "numpy", "sglang", "xformers"):
    try:
        print(f"{name:14s} {md.version(name)}")
    except md.PackageNotFoundError:
        print(f"{name:14s} MISSING")
PY
    echo "-- python 路径 --"
    command -v python3
  ' 2>&1

  echo
  echo "== 2. 模型量化配置 =="
  echo "-- config.json 的 quantization_config / compression_config --"
  docker exec "$CT" bash -lc "
    python3 - <<'PY'
import json
cfg = json.load(open('$MODEL/config.json'))
for key in ('architectures', 'torch_dtype', 'quantization_config', 'compression_config'):
    if key in cfg:
        print(key, '=', json.dumps(cfg[key], ensure_ascii=False))
PY
    echo '-- 目录内与量化相关的文件名 --'
    ls -1 $MODEL | grep -iE 'quant|scale|modelslim|README|config' | head -20
  " 2>&1

  echo
  echo "== 3. vLLM 选到的 quant method（不加载权重）=="
  docker exec "$CT" bash -lc "
    cd /tmp && python3 - <<'PY'
import importlib, json
import vllm
from vllm.model_executor.layers.quantization import get_quantization_config
fc = vllm.config.ModelConfig
cfg = fc(model='$MODEL', tokenizer='$MODEL', trust_remote_code=False,
        dtype='auto', seed=0, max_model_len=4096)
q = cfg.quantization
print('quantization =', q)
try:
    qc = get_quantization_config(q)
    print('config class =', type(qc).__module__ + '.' + type(qc).__name__)
    for a in ('weight_bits', 'activation_scheme', 'scheme', 'group_size', 'quant_method', 'packed_modules_mapping'):
        if hasattr(qc, a):
            print(' ', a, '=', getattr(qc, a))
except Exception as e:
    print('get_quantization_config failed:', type(e).__name__, e)
PY
  " 2>&1 | grep -vE '^(INFO|WARNING|W[0-9]{4})' | tail -25

  echo
  echo "== 4. perf 可用性 =="
  echo "-- kernel.perf_event_paranoid / kptr --"
  cat /proc/sys/kernel/perf_event_paranoid 2>&1
  cat /proc/sys/kernel/kptr_restrict 2>&1
  echo "-- 宿主 perf --"
  command -v perf && perf --version 2>&1
  echo "-- 容器内 perf --"
  docker exec "$CT" bash -lc 'command -v perf && perf --version' 2>&1
  echo "-- 容器内能否采到 PMU 事件（只读自采 1 秒）--"
  docker exec "$CT" bash -lc '
    command -v perf >/dev/null || { echo "perf not in container"; exit 0; }
    for ev in cycles instructions cpu-clock task-clock; do
      if perf stat -e $ev -x, -- true 2>/dev/null | grep -q "$ev"; then
        echo "OK   $ev"
      else
        echo "FAIL $ev"
      fi
    done
    echo "-- topdown 相关事件（参考周期/指令/槽位）--"
    perf list 2>/dev/null | grep -iE "stall|spec|retired|slot|frontend|backend" | head -12
    echo "-- 当前 perf 权限测试输出 --"
    perf stat -e cycles,instructions -- true 2>&1 | tail -8
  ' 2>&1
  echo "-- 宿主 PMU（sysfs）--"
  ls /sys/bus/event_source/devices/ 2>&1 | tr "\n" " "
  echo

  echo
  echo "== 5. 本地 vllm-ascend 镜像 =="
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.CreatedSince}}' \
    | grep -iE "vllm|mindie" | sort

  echo
  echo "== 6. NPU 当前占用（确认空闲）=="
  timeout 20 npu-smi info 2>&1 | grep -E "^\| [0-9] |Process id|No running|process" | head -24

  echo
  echo "### 完成：以上均为只读探测；请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
