#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。确认 vllm 0.30 的 --hf-overrides 能否把 engram_layer_ids 置空（关闭 engram）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

MODEL=/data/weights/DeepSeek-V4.1-Flash-1017

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 只读确认 hf-overrides 关闭 engram 的可行性"
  echo

  echo "== 1. vllm 0.30 CLI 是否有 --hf-overrides =="
  timeout 30 docker exec cpu_moe bash -lc '
    vllm serve --help 2>/dev/null | grep -n -A3 "hf-overrides" | head -10
    echo "-- arg_utils 中 hf_overrides 处理 --"
    grep -n "hf_overrides" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/engine/arg_utils.py | head -20
  ' 2>&1 | head -40

  echo
  echo "== 2. 用 hf_overrides 构造 DeepseekV41Config 看 engram_layer_ids =="
  timeout 60 docker exec cpu_moe bash -lc "python3 - <<'PY' 2>&1 | tail -25
from vllm.transformers_utils.config import get_config
cfg = get_config('$MODEL', trust_remote_code=True)
print('before:', getattr(cfg, 'engram_layer_ids', None))
# 模拟 vllm hf_overrides：dict 合并进 config
cfg2 = get_config('$MODEL', trust_remote_code=True, hf_overrides={'engram_layer_ids': []})
print('after hf_overrides:', getattr(cfg2, 'engram_layer_ids', None))
from vllm_ascend.models.deepseek_v41.engram.common import engram_enabled
print('engram_enabled after:', engram_enabled(cfg2))
PY"
  echo "-- get_config 的 hf_overrides 签名 --"
  timeout 10 docker exec cpu_moe bash -lc '
    grep -n "def get_config" -A30 /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/transformers_utils/config.py | grep -n "hf_overrides\|def get_config" | head -10
  ' 2>&1 | head -20

  echo
  echo "== 3. ModelConfig 层如何应用 hf_overrides =="
  timeout 10 docker exec cpu_moe bash -lc '
    grep -n "hf_overrides" /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/config/model.py | head -20
  ' 2>&1 | head -30

  echo
  echo "== 4. 1017 模型目录是否有其他可选开关（README/inference 目录） =="
  ls "$MODEL/inference" 2>&1 | head -10
  ls "$MODEL/encoding" 2>&1 | head -10

  echo
  echo "### 完成：hf-overrides 关闭 engram 可行性检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
