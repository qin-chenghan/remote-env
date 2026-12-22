#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读盘点 dsv4_1（V4.1 栈）各组件/分支/配置，确认是否有 cpu_moe 支持。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

D41=/data/l00955465/dsv4_1

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 只读盘点 V4.1 栈组件与配置"
  echo

  echo "== 1. dsv4_1/vllm-ascend git 状态 =="
  git -C "$D41/vllm-ascend" branch -a 2>&1 | head -20
  git -C "$D41/vllm-ascend" log --oneline -5 2>&1 | head -8
  git -C "$D41/vllm-ascend" status --porcelain 2>&1 | head -20

  echo
  echo "== 2. dsv4_1/vllm-ascend 全仓找 cpu_moe / CpuMoe / NZMOE =="
  grep -rIl "cpu_moe\|CpuMoe\|NZMOE\|cpu_moe_compute" "$D41/vllm-ascend" 2>/dev/null | grep -v __pycache__ | head -20 || echo "(无)"

  echo
  echo "== 3. dsv4_1/vllm-ascend expert_offload 配置校验（model_type / 量化） =="
  sed -n 1,120p "$D41/vllm-ascend/vllm_ascend/distributed/expert_transfer/expert_offload_config.py" 2>/dev/null

  echo
  echo "== 4. dsv4_1/vllm-ascend expert_transfer 目录 =="
  ls -la "$D41/vllm-ascend/vllm_ascend/distributed/expert_transfer" 2>/dev/null | head -30

  echo
  echo "== 5. dsv4_1/vllm-ascend 量化类型 / deepseek_v4_fp8 =="
  grep -n "deepseek_v4_fp8\|W4A8\|MXFP\|quant_type" "$D41/vllm-ascend/vllm_ascend/quantization/quant_type.py" 2>/dev/null | head -30
  echo "-- 量化方法文件 --"
  ls "$D41/vllm-ascend/vllm_ascend/quantization/methods/" 2>/dev/null | head -30

  echo
  echo "== 6. V4.1 模型结构文件 =="
  ls "$D41/vllm-ascend/vllm_ascend/models/deepseek_v41" 2>/dev/null | head -30
  grep -n "class DeepseekV41MoE\|class DeepseekV41Mixture\|swiglu_limit\|SiluAndMul\|FusedMoEFactory\|hash" "$D41/vllm-ascend/vllm_ascend/models/deepseek_v41/model.py" 2>/dev/null | head -30

  echo
  echo "== 7. V4.1 模型 config.json 关键字段 =="
  python3 - /data/weights/DeepSeek-V4.1-Flash-1017/config.json <<'PY' 2>&1 | head -40
import json, sys
c = json.load(open(sys.argv[1]))
t = c.get("text_config", c)
keys = ("model_type", "architectures", "n_routed_experts", "n_shared_experts", "num_experts_per_tok",
        "hidden_size", "moe_intermediate_size", "swiglu_limit", "scoring_func", "norm_topk_prob",
        "routed_scaling_factor", "num_hidden_layers", "num_nextn_predict_layers", "vocab_size",
        "num_hash_layers", "vision_n_layers", "first_k_dense_replace")
print({k: t.get(k) for k in keys if k in t})
print("quantization_config:", c.get("quantization_config"))
print("top-level keys:", sorted(c.keys())[:30])
PY

  echo
  echo "== 8. dsv4_1 其他组件 =="
  ls -la "$D41/runtime/config" 2>/dev/null | head -20
  for f in "$D41"/runtime/config/*; do [[ -f "$f" ]] && { echo "-- $f --"; head -40 "$f"; }; done 2>/dev/null | head -80
  echo "-- substitution/vllm-ascend --"
  git -C "$D41/substitution/vllm-ascend" log --oneline -3 2>&1 | head -5
  git -C "$D41/substitution/vllm-ascend" branch --show-current 2>&1 | head -2

  echo
  echo "== 9. 两个 vllm-ascend 仓的关系 =="
  echo "cpu_moe/vllm-ascend:"; git -C /data/l00955465/cpu_moe/vllm-ascend log --oneline -1 2>&1; git -C /data/l00955465/cpu_moe/vllm-ascend branch --show-current 2>&1
  echo "dsv4_1/vllm-ascend:"; git -C "$D41/vllm-ascend" log --oneline -1 2>&1; git -C "$D41/vllm-ascend" branch --show-current 2>&1
  echo "-- 是否同一 origin --"
  git -C /data/l00955465/cpu_moe/vllm-ascend remote -v 2>&1 | head -2
  git -C "$D41/vllm-ascend" remote -v 2>&1 | head -2

  echo
  echo "### 完成：V4.1 栈盘点"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
