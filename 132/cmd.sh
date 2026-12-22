#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。查 1017 子目录 + 各容器里的 vllm 0.34 环境（新 fork 需要 0.34）。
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
  echo "### script: 132 查 1017 子目录与 vllm 0.34 环境"
  echo

  echo "== 1. 1017 子目录 DeepSeek-V4.1-Flash-1017/ =="
  ls -la "$MODEL/DeepSeek-V4.1-Flash-1017" 2>&1 | head -20
  find "$MODEL/DeepSeek-V4.1-Flash-1017" -maxdepth 2 -name "config.json" 2>/dev/null | head -5
  for f in $(find "$MODEL/DeepSeek-V4.1-Flash-1017" -maxdepth 2 -name "config.json" 2>/dev/null | head -3); do
    echo "-- $f --"
    python3 - "$f" <<'PY' 2>&1 | head -10
import json, sys
c = json.load(open(sys.argv[1]))
t = c.get("text_config", c)
print({k: t.get(k) for k in ("model_type","n_routed_experts","engram_layer_ids","num_experts_per_tok","hidden_size")})
print("quant:", c.get("quantization_config"))
PY
  done

  echo
  echo "== 2. 各容器 vllm 版本（/vllm-workspace/vllm 或 site-packages） =="
  for c in moe_offload_mrv2 cpu_moe dsv41_ep32_prof_npu4_40L_20261222 k84237272-vllm-a5-dev s00820735-vllm-a5-r220; do
    timeout 10 docker inspect "$c" >/dev/null 2>&1 || continue
    echo "-- $c --"
    timeout 15 docker exec "$c" bash -lc '
      for p in /usr/local/python3.11.10/lib/python3.11/site-packages/vllm/__init__.py /vllm-workspace/vllm/vllm/__init__.py; do
        [ -f "$p" ] && grep -h "__version__" "$p" 2>/dev/null | head -2
      done
      ls -d /vllm-workspace/vllm 2>/dev/null
      python3 -c "import vllm; print(\"vllm:\", vllm.__version__, vllm.__file__)" 2>/dev/null | tail -1
      python3 -c "import vllm_ascend; print(\"vllm_ascend:\", vllm_ascend.__file__)" 2>/dev/null | tail -1
    ' 2>&1 | head -10
  done

  echo
  echo "== 3. 153 dsv4_1 栈用哪个容器跑？ =="
  head -30 /data/l00955465/dsv4_1/run_dsv41_offload.sh 2>/dev/null | grep -n "container\|docker\|Run inside" | head -5
  echo "-- dsv4_1/vllm-ascend 的分支和 vllm 版本要求 --"
  git -C /data/l00955465/dsv4_1/vllm-ascend branch --show-current 2>&1 | head -2
  grep -rn "vllm_version_is(\"0\." /data/l00955465/dsv4_1/vllm-ascend/vllm_ascend/utils.py 2>/dev/null | head -3
  grep -rn "VLLM_VERSION" /data/l00955465/dsv4_1/run_dsv41_offload.sh 2>/dev/null | head -5

  echo
  echo "== 4. 容器内是否有 /vllm-workspace/vllm（0.34 源码） =="
  timeout 10 docker exec cpu_moe bash -lc 'ls -d /vllm-workspace 2>&1; ls /opt 2>&1 | head -10' 2>&1 | head -15
  echo "-- 宿主 /data 下是否有 vllm 0.34 源码 --"
  ls -d /data/*/vllm /data/*/*/vllm /home/*/vllm* 2>/dev/null | head -10
  find /data/l00955465 -maxdepth 3 -name "vllm" -type d 2>/dev/null | head -10

  echo
  echo "### 完成：1017 子目录与 vllm 0.34 环境检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
