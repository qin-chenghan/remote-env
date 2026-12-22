#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读探测。V4.1 适配落地前的最后确认（RoutedExperts 属性、量化覆盖、1017 体积/engram、可复用 so、CLI）。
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
  echo "### script: 132 V4.1 适配落地前只读确认"
  echo

  echo "== 1. vllm 0.30 RoutedExperts / FusedMoEConfig 属性 =="
  timeout 30 docker exec cpu_moe bash -lc '
    python3 - <<"PY" 2>&1 | tail -50
import inspect, dataclasses
import vllm.model_executor.layers.fused_moe.routed_experts as re_mod
from vllm.model_executor.layers.fused_moe.config import FusedMoEConfig
print("FusedMoEConfig dataclass fields:", [f.name for f in dataclasses.fields(FusedMoEConfig)])
src = inspect.getsource(re_mod)
for kw in ("self.top_k", "self.activation", "self.apply_router_weight_on_input", "self.layer_name", "self.local_num_experts", "self.moe_config"):
    print(f"RoutedExperts source has {kw}:", kw in src)
for line in src.splitlines():
    if "self.top_k" in line or "self.activation" in line or "self.layer_name" in line:
        print("  |", line.strip()[:140])
PY
  ' 2>&1 | tail -40

  echo
  echo "== 2. vllm deepseek_v41 quant_config override 逻辑 =="
  timeout 10 docker exec cpu_moe bash -lc 'sed -n 120,190p /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/models/deepseek_v41/quant_config.py' 2>&1 | head -80

  echo
  echo "== 3. swa_bounded_replay / CLI 标志 =="
  timeout 15 docker exec cpu_moe bash -lc '
    grep -n "swa_bounded_replay" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/cache.py | head -10
    vllm serve --help 2>/dev/null | grep -E "no-swa-bounded-replay|engram-config|safetensors-load-strategy|quantization" | head -10
  ' 2>&1 | head -30

  echo
  echo "== 4. 1017 体积与 engram/权重统计 =="
  du -sh /data/weights/DeepSeek-V4.1-Flash-1017 2>&1 | tail -1
  ls /data/weights/DeepSeek-V4.1-Flash-1017/model.safetensors.index.json 2>&1
  python3 - /data/weights/DeepSeek-V4.1-Flash-1017/model.safetensors.index.json <<'PY' 2>&1 | head -40
import json, sys, collections
idx = json.load(open(sys.argv[1]))
wm = idx.get("weight_map", {})
print("num tensors:", len(wm))
by = collections.Counter()
for k, v in wm.items():
    if ".engram." in k:
        by["engram"] += 1
    elif "experts." in k:
        by["routed_experts"] += 1
    elif "shared_experts" in k:
        by["shared_experts"] += 1
    elif "mtp" in k or k.startswith("draft"):
        by["mtp/draft"] += 1
    else:
        by["other"] += 1
print("tensor groups:", dict(by))
eng = [k for k in wm if ".engram." in k][:12]
print("engram tensor names sample:", eng)
print("total_size in index:", idx.get("metadata", {}).get("total_size"))
PY

  echo
  echo "== 5. 已装 vllm_ascend_C.so 是否含 V4.1 所需 op =="
  timeout 15 docker exec cpu_moe bash -lc '
    P=/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend
    python3 - <<"PY" 2>&1 | tail -30
import re, subprocess
so = "/usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend/vllm_ascend_C.cpython-311-x86_64-linux-gnu.so"
out = subprocess.run(["strings", so], capture_output=True, text=True).stdout
ops = sorted(set(re.findall(r"^(_?npu_[a-zA-Z0-9_]+|compressor[a-zA-Z0-9_]*|fused_[a-zA-Z0-9_]+|indexer_region_score|kv_compress_epilog_v2|inplace_partial_rotary_mul|mla_preprocess|rms_norm[a-zA-Z0-9_]*|dynamic_[a-zA-Z0-9_]*|grouped_matmul[a-zA-Z0-9_]*|moe_gating_top_k_hash|device_print[a-zA-Z0-9_]*|get_physical_device_id|get_npu_view_from_cpu_tensor|supports_eccpu_offload|register_pinned_host_mmap|unregister_pinned_host_mmap|swap_blocks_batch|transpose_kv_cache_by_block|qsa_union_inputs)$", out, re.M)))
print("op-like strings:", len(ops))
need = ["npu_hc_pre_v3", "npu_hc_post", "kv_compress_epilog_v2", "npu_quant_lightning_indexer_v3",
        "npu_quant_sparse_lightning_indexer_metadata", "compressor", "compressor_metadata",
        "npu_quant_lightning_indexer_v2", "npu_quant_lightning_indexer_v2_metadata",
        "npu_sparse_attn_sharedkv", "npu_sparse_attn_sharedkv_metadata",
        "npu_quant_lightning_indexer_local_candidates", "fused_engram", "get_physical_device_id"]
for n in need:
    print(f"  {n}:", n in ops or n in out)
print("sample ops:", ops[:40])
PY
  ' 2>&1 | head -60

  echo
  echo "== 6. fork 对 _version / _build_info 的引用 =="
  timeout 10 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    grep -rn "_version\b\|__version__" vllm_ascend/__init__.py vllm_ascend/platform.py vllm_ascend/utils.py vllm_ascend/envs.py 2>/dev/null | head -20
    echo "-- _build_info refs --"
    grep -rn "_build_info" vllm_ascend --include="*.py" | head -10
    echo "-- installed _version --"
    sed -n 20,32p /usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend/_version.py
  ' 2>&1 | head -40

  echo
  echo "== 7. fork engram preflight / 表规模 =="
  timeout 10 docker exec cpu_moe bash -lc '
    cd /home/qch/moe-offload/vllm-ascend
    grep -n "def preflight_engram_checkpoint" -A40 vllm_ascend/models/deepseek_v41/engram/embedding.py | head -60
  ' 2>&1 | head -70

  echo
  echo "== 8. 容器内 vllm_ascend 的 expert_offload 配置 schema（旧栈）与 fork 对比 =="
  timeout 10 docker exec cpu_moe bash -lc '
    grep -n "class ExpertOffloadConfig\|class CpuMoeConfig" -A25 /usr/local/python3.11.10/lib/python3.11/site-packages/vllm_ascend/ascend_config.py 2>/dev/null | head -60
  ' 2>&1 | head -70

  echo
  echo "### 完成：V4.1 适配落地前确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
