#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只跑 /data/l00955465/cpu_moe/run_cpu_moe.sh 一轮，不查 NPU 状态、不探测目录。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

NPU="${NPU:-4}"
MODEL_PATH="${MODEL_PATH:-/data/weights/DeepSeek-V4.1-Flash-1017}"
RUN_TIMEOUT="${RUN_TIMEOUT:-300}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 运行 run_cpu_moe.sh 一轮（NPU=$NPU MODEL_PATH=$MODEL_PATH timeout=${RUN_TIMEOUT}s）"
  echo

  echo "== 运行 run_cpu_moe.sh（容器 cpu_moe 内，${RUN_TIMEOUT}s 后自动结束） =="
  timeout "$RUN_TIMEOUT" docker exec \
    -e NPU="$NPU" -e MODEL_PATH="$MODEL_PATH" \
    cpu_moe bash -lc 'bash /data/l00955465/cpu_moe/run_cpu_moe.sh' 2>&1 | tail -400
  echo "run_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：run_cpu_moe.sh 一轮"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
