#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读探测 NPU/候选模型 + 在容器 cpu_moe 内跑一次 run_cpu_moe.sh 自检
#       （CPU_MOE_CHECK_ONLY=1：只校验环境/配置，不加载模型、不初始化 NPU）。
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
  echo "### script: 132 探测 NPU/模型 + run_cpu_moe.sh CHECK_ONLY 自检"
  echo

  echo "== 1. NPU 占用（只读） =="
  timeout 5 npu-smi info 2>&1 | head -45 || echo "(npu-smi 失败)"

  echo
  echo "== 2. 候选模型目录（只读） =="
  CANDS=(
    /data/weights/DeepSeek-V4.1-Flash-1017
    /data/s00988094/model/DeepSeek-V4-Flash-0731-w4a4
    /data/g00872988/DeepSeek-V4-Flash-0731-32x32-noperm-hot5050125-identity-v3-20261113-scale13zero
    /data/l00955465/dsv4_1
  )
  MODEL_DIR=""
  for d in "${CANDS[@]}"; do
    echo "-- $d --"
    if [[ -d "$d" ]]; then
      ls -ld "$d" 2>/dev/null
      ls "$d" 2>/dev/null | head -12
      if [[ -f "$d/config.json" ]]; then
        python3 - "$d/config.json" <<'PY' 2>/dev/null || true
import json, sys
c = json.load(open(sys.argv[1]))
keys = ("model_type", "architectures", "quantization_config", "num_hidden_layers",
        "num_experts", "num_experts_per_tok", "hidden_size")
print({k: c.get(k) for k in keys if k in c})
PY
      else
        echo "(无 config.json)"
      fi
      if [[ -z "$MODEL_DIR" && -f "$d/config.json" ]] && compgen -G "$d/*.safetensors" >/dev/null 2>&1; then
        MODEL_DIR="$d"
        echo ">>> 选中为本次 CHECK_ONLY 的 MODEL_PATH"
      fi
    else
      echo "(不存在)"
    fi
  done
  echo "MODEL_DIR=${MODEL_DIR:-<none>}"

  echo
  echo "== 3. 容器 cpu_moe 状态（只读） =="
  timeout 5 docker inspect cpu_moe --format 'status={{.State.Status}} image={{.Config.Image}}' 2>&1 || echo "(docker inspect 失败)"

  echo
  echo "== 4. 在容器 cpu_moe 内跑 run_cpu_moe.sh 自检（CPU_MOE_CHECK_ONLY=1） =="
  if [[ -n "$MODEL_DIR" ]] && timeout 5 docker inspect cpu_moe >/dev/null 2>&1; then
    timeout 180 docker exec cpu_moe bash -lc \
      "CPU_MOE_CHECK_ONLY=1 MODEL_PATH='$MODEL_DIR' bash /data/l00955465/cpu_moe/run_cpu_moe.sh" 2>&1 | tail -100
    echo "check_rc=${PIPESTATUS[0]}"
  else
    echo "(跳过：无可用模型目录或容器 cpu_moe 不存在)"
  fi

  echo
  echo "### 完成：132 CHECK_ONLY 自检"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
