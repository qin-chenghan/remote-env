#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。只解包 payload / r14 到 /home/qch/plugins/（不动 venv，PGO 未就绪）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
PLUGINS=/home/qch/plugins
R14=$PLUGINS/r14

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：落源码到 $PLUGINS（不动 venv）"

  echo
  echo "===== 1. 解包 plugins payload ====="
  ls -l "$DIR/payload/plugins_payload.tgz" 2>&1
  mkdir -p "$PLUGINS"
  tar xzf "$DIR/payload/plugins_payload.tgz" -C "$PLUGINS" 2>&1 | tail -2
  chmod -R a+rX "$PLUGINS"
  echo "-- 顶层 --"; ls -la "$PLUGINS" | sed 's/^.*[0-9] //'
  echo "-- 目录树(2 层) --"; find "$PLUGINS" -maxdepth 2 -type d | sort

  echo
  echo "===== 2. 解压 r14 到 $R14 ====="
  ls -l "$DIR/payload/r14.zip" 2>&1
  rm -rf "$R14"; mkdir -p "$R14"
  unzip -q "$DIR/payload/r14.zip" -d "$R14" 2>&1 | tail -2
  R14DIR="$R14/host-opt-pr-validation-20261106-r14"
  ls "$R14DIR" | head -20
  echo "-- SHA256SUMS 校验 --"
  (cd "$R14DIR" && sha256sum -c SHA256SUMS 2>&1 | tail -5)

  echo
  echo "===== 3. 确认 venv 未被触碰 ====="
  docker exec corex5-py311 bash -lc 'ls /opt/corex311/lib/python3.11/site-packages/vllm/v1/worker/host_opt.py 2>/dev/null && echo "已装(不应该)" || echo "venv 干净(未装 host_opt)"'

  echo
  echo "===== 4. /home/qch/plugins 关键文件清单 ====="
  ls -l "$PLUGINS"/prefill_fuse/vllm_prefill_fuse/__init__.py \
        "$PLUGINS"/qkkv/vllm_qkkv_fuse/__init__.py \
        "$PLUGINS"/qkkv/vllm_qkkv_fuse/kernel.py 2>&1
  ls "$PLUGINS/host_opt/patched/vllm" 2>/dev/null | head
  ls "$PLUGINS/host_opt/native" 2>/dev/null
  ls "$PLUGINS/torch_attr_fastpath" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
