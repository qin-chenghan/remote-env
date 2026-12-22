#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读确认可用模型路径（V4-Flash / V4.1）与 dsv4_1 启动脚本里的 MODEL/SPECULATIVE 配置。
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
  echo "### script: 132 只读确认模型路径与 dsv4_1 启动脚本配置"
  echo

  echo "== 1. /data/l00955465/dsv4_1 下的脚本（MODEL/SPECULATIVE 相关行） =="
  ls -la /data/l00955465/dsv4_1/*.sh 2>/dev/null || echo "(无 sh)"
  for f in /data/l00955465/dsv4_1/*.sh; do
    [[ -f "$f" ]] || continue
    echo "-- $f --"
    grep -nE 'MODEL|model|speculative|num_speculative|dspark|num_device_experts|cpuinfer_threads|CPU_THREADS|NPU' "$f" 2>/dev/null | head -40
  done

  echo
  echo "== 2. 磁盘上的 V4 checkpoint 目录 =="
  timeout 20 find /data /home/share -maxdepth 4 -type f -name config.json 2>/dev/null | while read -r f; do
    python3 - "$f" <<'PY' 2>/dev/null
import json, sys, os
f = sys.argv[1]
try:
    c = json.load(open(f))
except Exception:
    sys.exit(0)
mt = c.get("model_type")
if mt and ("deepseek" in str(mt) or "v4" in str(mt).lower()):
    print(f"{os.path.dirname(f)} | model_type={mt} | arch={c.get('architectures')} | quant={c.get('quantization_config')}")
PY
  done

  echo
  echo "== 3. run_cpu_moe.sh 中 speculative / MODEL_PATH 相关行 =="
  grep -nE 'MODEL_PATH|SPECULATIVE_CONFIG|num_speculative|method|dspark' /data/l00955465/cpu_moe/run_cpu_moe.sh 2>/dev/null | head -30

  echo
  echo "### 完成：模型路径确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
