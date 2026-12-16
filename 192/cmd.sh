#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。在 192 布置 /home/qch/plugins/（从 remote-env 的 payload 解包，不碰 venv）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

PLUGINS=/home/qch/plugins
PAYLOAD="$DIR/payload/plugins_payload.tgz"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：布置 /home/qch/plugins/"

  echo
  echo "===== 1. payload 到位 ====="
  ls -l "$PAYLOAD" 2>&1
  tar tzf "$PAYLOAD" 2>/dev/null | wc -l

  echo
  echo "===== 2. 解包到 $PLUGINS ====="
  mkdir -p "$PLUGINS"
  tar xzf "$PAYLOAD" -C "$PLUGINS" 2>&1 | tail -3
  chmod -R a+rX "$PLUGINS"
  find "$PLUGINS" -maxdepth 2 -type d | sort

  echo
  echo "===== 3. 关键文件 ====="
  ls -l "$PLUGINS"/prefill_fuse/vllm_prefill_fuse/__init__.py \
        "$PLUGINS"/qkkv/vllm_qkkv_fuse/__init__.py \
        "$PLUGINS"/qkkv/vllm_qkkv_fuse/kernel.py \
        "$PLUGINS"/qkkv/vllm_greedy_fuse/__init__.py 2>&1 | head
  echo "-- host_opt patched --"
  find "$PLUGINS/host_opt/patched" -type f | wc -l
  echo "-- host_opt native --"
  find "$PLUGINS/host_opt/native" -type f | sort
  echo "-- torch fastpath --"
  ls -l "$PLUGINS"/torch_attr_fastpath/torch_module_attr_fastpath/_native.c 2>&1

  echo
  echo "===== 4. 说明：只暂存，未改 venv ====="
  echo "venv /opt/corex311 里暂未改动；真正启用时再按需安装/构建"

  echo
  echo "===== 5. base 9case 进度（顺带）====="
  tail -2 /home/qch/scripts/litehost_perf/base_run.log 2>/dev/null
  ls /home/qch/scripts/litehost_perf/vllmBench/1216-base_*/bs8_*.json 2>/dev/null | wc -l
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
