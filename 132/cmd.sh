#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读确认 /data/codex-models 在宿主与容器 cpu_moe 内是否可见、内容是什么。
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
  echo "### script: 132 只读确认 /data/codex-models 可见性"
  echo

  echo "== 1. 宿主 /data/codex-models =="
  ls -ld /data/codex-models 2>&1 || true
  readlink -f /data/codex-models 2>&1 || true
  ls -la /data/codex-models 2>&1 | head -20 || true
  ls -la /data/codex-models/DeepSeek-V4-Flash-0731 2>&1 | head -20 || true
  echo "-- config.json --"
  python3 - /data/codex-models/DeepSeek-V4-Flash-0731/config.json <<'PY' 2>&1 | head -20 || true
import json, sys
c = json.load(open(sys.argv[1]))
print({k: c.get(k) for k in ("model_type", "architectures", "quantization_config", "num_hidden_layers", "num_experts_per_tok", "hidden_size")})
PY

  echo
  echo "== 2. 容器 cpu_moe 内 /data/codex-models =="
  timeout 10 docker exec cpu_moe bash -lc '
    ls -ld /data/codex-models 2>&1 || true
    ls -la /data/codex-models 2>&1 | head -20 || true
    ls -la /data/codex-models/DeepSeek-V4-Flash-0731 2>&1 | head -20 || true
  ' 2>&1 | head -40 || true

  echo
  echo "== 3. 宿主 /data 顶层（含隐藏/符号链接） =="
  ls -la /data 2>&1 | head -40 || true

  echo
  echo "### 完成：codex-models 可见性确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
