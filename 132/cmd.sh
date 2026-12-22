#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。V4.1 适配收尾确认：
#   1. 1017 engram tensor dtype/shape/大小
#   2. 旧分支 load_engram_rotation_block（无 quarot 时回退）
#   3. 153 cpu_backend/lib 与 backend package 的 _dispatch/_stream_wait
#   4. 153 源码 routed_experts.py:781 模型校验原文
#   5. 153 源码 V4.1 model.py 与 upstream 旧分支是否一致（md5 对比关键文件）
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

MODEL=/data/weights/DeepSeek-V4.1-Flash-1017
OLD=/data/l00955465/cpu_moe/vllm-ascend
WORK=/data/l00955465/cpu_moe/work/native-current-v2

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 V4.1 适配收尾只读确认"
  echo

  echo "== 1. 1017 engram tensor dtype/shape/大小 =="
  timeout 60 docker exec cpu_moe bash -lc "python3 - <<'PY' 2>&1 | tail -40
import json, struct
from pathlib import Path
root = Path('$MODEL')
idx = json.load(open(root/'model.safetensors.index.json'))
wm = idx['weight_map']
eng = sorted(k for k in wm if 'engram' in k)
files = sorted({wm[k] for k in eng})
print('engram files:', files)
for f in files:
    p = root / f
    with open(p, 'rb') as fh:
        n = struct.unpack('<Q', fh.read(8))[0]
        header = json.loads(fh.read(n))
    for k in eng:
        if wm.get(k) == f:
            info = header.get(k)
            if info:
                print(k, 'dtype=', info.get('dtype'), 'shape=', info.get('shape'), 'offsets=', info.get('data_offsets'))
PY"
  echo "-- 1017 total model size --"
  du -sh "$MODEL" 2>&1 | tail -1

  echo
  echo "== 2. 旧分支 load_engram_rotation_block（153 源码） =="
  grep -n "def load_engram_rotation_block" -A40 "$OLD/vllm_ascend/models/deepseek_v41/engram/common.py" 2>&1 | head -50

  echo
  echo "== 3. 153 产物补充 =="
  echo "-- cpu_backend 目录 --"; ls -la "$OLD/vllm_ascend/expert_offload/cpu_backend" 2>&1 | head -20
  echo "-- cpu_backend/lib --"; ls -la "$OLD/vllm_ascend/expert_offload/cpu_backend/lib" 2>&1 | head -10
  echo "-- backend/package/cpu_moe_compute 全部文件 --"; find "$WORK/backend/package/cpu_moe_compute" -maxdepth 2 -type f 2>&1 | head -40
  echo "-- 153 是否有 _dispatch/_stream_wait --"; find "$OLD" "$WORK" -name "_dispatch*.so" -o -name "_stream_wait*.so" 2>/dev/null | head -10

  echo
  echo "== 4. 153 源码 routed_experts.py 模型校验原文 =="
  sed -n 770,800p "$OLD/vllm_ascend/ops/fused_moe/routed_experts.py" 2>&1

  echo
  echo "== 5. 153 源码关键文件 vs 旧分支 HEAD 的 md5（只比几个文件） =="
  for f in vllm_ascend/ops/fused_moe/routed_experts.py vllm_ascend/models/deepseek_v41/model.py vllm_ascend/expert_offload/routed_experts.py vllm_ascend/expert_offload/expert_offload_manager.py vllm_ascend/worker/model_runner_v1.py; do
    echo "$f: $(md5sum "$OLD/$f" 2>/dev/null | cut -d' ' -f1)"
  done
  echo "-- 153 git log --"; git -C "$OLD" log --format='%h %ci %s' -1 2>&1
  echo "-- 153 run_cpu_moe.sh 关键 env（V1/V2 runner、port、NPU、num_device_experts） --"
  grep -nE "VLLM_USE_V1|VLLM_USE_V2_MODEL_RUNNER|CARDS=|PORT=|NDE|num_device_experts|CPU_THREADS|VLLM_ASCEND_OFFLOAD_THRESHOLD|max_num_tokens" /data/l00955465/cpu_moe/run_cpu_moe.sh 2>/dev/null | head -20

  echo
  echo "### 完成：V4.1 适配收尾确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
