#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。V4.1 适配待确认项（A-E）：
#   A. 1017 config 解析后的 model_type / hf_text_config
#   B. 旧分支源码（153 cpu_moe/vllm-ascend）V4.1 normalize 调用链
#   C. 153 work/native-current-v2 产物完整性
#   D. 153 旧分支源码状态 / 是否可直接复用
#   E. 1017 engram 权重与 quarot 文件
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
  echo "### script: 132 V4.1 适配待确认项只读检查（A-E）"
  echo

  echo "== A. 1017 config 解析（model_type / hf_text_config） =="
  timeout 60 docker exec cpu_moe bash -lc "python3 - <<'PY' 2>&1 | tail -40
import json
p = '$MODEL/config.json'
c = json.load(open(p))
print('top model_type:', c.get('model_type'))
tc = c.get('text_config') or {}
print('text_config model_type:', tc.get('model_type'))
print('text_config has num_hash_layers:', 'num_hash_layers' in tc)
print('text_config keys sample:', sorted(tc.keys())[:40])
from vllm.transformers_utils.config import get_config
cfg = get_config('$MODEL', trust_remote_code=True)
print('get_config type:', type(cfg).__name__)
print('get_config model_type:', getattr(cfg, 'model_type', None))
t = getattr(cfg, 'text_config', None)
print('cfg.text_config type:', type(t).__name__ if t is not None else None)
print('cfg.text_config.model_type:', getattr(t, 'model_type', None) if t is not None else None)
print('cfg has num_hash_layers:', hasattr(cfg, 'num_hash_layers'))
print('cfg.text_config has num_hash_layers:', hasattr(t, 'num_hash_layers') if t is not None else None)
PY"
  echo "-- vllm ModelConfig hf_text_config 定义 --"
  timeout 10 docker exec cpu_moe bash -lc '
    grep -rn "hf_text_config" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/model.py | head -20
    echo "---"
    grep -n "def hf_text_config\|hf_text_config =" -A8 /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/model.py | head -40
  ' 2>&1 | head -60

  echo
  echo "== B. 旧分支源码（$OLD）状态与 V4.1 normalize 调用链 =="
  git -C "$OLD" log --oneline -2 2>&1 | head -3
  git -C "$OLD" branch --show-current 2>&1
  git -C "$OLD" status --porcelain 2>&1 | head -10
  echo "-- model.py normalize 调用点 --"
  grep -n "normalize_deepseek_v41_config\|def __init__\|self.hash = " "$OLD/vllm_ascend/models/deepseek_v41/model.py" 2>/dev/null | head -30
  echo "-- hf_text_config 与 hf_config 是否同一对象？看 vllm ModelConfig --"
  echo "(见 A 段 vllm ModelConfig 定义)"

  echo
  echo "== C. 153 构建产物 $WORK 完整性 =="
  ls -la "$WORK" 2>&1 | head -20
  echo "-- lrc --"; ls -la "$WORK/lrc" 2>&1 | head -10
  echo "-- backend/package/cpu_moe_compute --"; ls -la "$WORK/backend/package/cpu_moe_compute" 2>&1 | head -25
  echo "-- 153 vllm_ascend_C.so --"; ls -la "$OLD/vllm_ascend/vllm_ascend_C"*.so 2>&1 | head -5
  echo "-- 153 _cann_ops_custom --"; ls "$OLD/vllm_ascend/_cann_ops_custom/vendors/custom_transformer" 2>&1 | head -10
  echo "-- manifests --"; head -c 400 "$WORK/source_manifest.json" 2>&1; echo
  head -c 400 "$WORK/reuse_manifest.json" 2>&1; echo

  echo
  echo "== D. 153 旧分支源码是否可直接复用 =="
  echo "-- 153 源码 git HEAD --"; git -C "$OLD" log --format='%h %ci %s' -1 2>&1
  echo "-- 153 源码是否有 _build_info.py --"; cat "$OLD/vllm_ascend/_build_info.py" 2>&1 | head -5
  echo "-- 153 源码 vs upstream 旧分支 3572a83c1 的差异（本地无法比，仅看 153 是否有未提交改动） --"
  git -C "$OLD" diff --stat 2>&1 | tail -5
  echo "-- 153 源码中的 expert_offload 文件 --"; ls "$OLD/vllm_ascend/expert_offload" 2>&1 | head -30
  echo "-- 153 的 run_cpu_moe.sh 是否还在 --"; ls -la /data/l00955465/cpu_moe/run_cpu_moe.sh 2>&1

  echo
  echo "== E. 1017 engram 权重与 quarot 文件 =="
  python3 - "$MODEL" <<'PY' 2>&1 | head -30
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
idx = root / "model.safetensors.index.json"
if idx.is_file():
    wm = json.load(open(idx)).get("weight_map", {})
    eng = [k for k in wm if "engram" in k]
    print("engram tensors:", len(eng))
    for k in eng[:12]:
        print("  ", k)
else:
    print("no index.json")
for p in ("optional/quarot.safetensors", "optional", "model.safetensors.index.json"):
    q = root / p
    print(p, "exists:", q.exists(), (q.stat().st_size if q.is_file() else ""))
PY
  echo "-- model dir listing (head) --"
  ls "$MODEL" 2>&1 | head -20

  echo
  echo "### 完成：V4.1 适配待确认项检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
