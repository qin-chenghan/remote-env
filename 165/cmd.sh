#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认昇腾的 execute_model 是否复用 annotate_profile，
#   决定插入点：是覆盖 annotate_profile（和天数一致），还是覆盖 execute_model。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 确认昇腾 execute_model 与 annotate_profile 的关系（只读）"

  echo
  echo "== 1. vLLM 主包 execute_model 全文（800-880 行）=="
  docker exec "$CT" bash -lc '
    sed -n "800,880p" /vllm-workspace/vllm/vllm/v1/worker/gpu_worker.py' 2>&1 | head -70

  echo
  echo "== 2. NPUWorker.execute_model 全文（611 行起）=="
  docker exec "$CT" bash -lc '
    sed -n "600,690p" /vllm-workspace/vllm-ascend/vllm_ascend/worker/worker.py' 2>&1 | head -70

  echo
  echo "== 3. NPUWorker 是否调用 annotate_profile =="
  docker exec "$CT" bash -lc '
    grep -n "annotate_profile" /vllm-workspace/vllm-ascend/vllm_ascend/worker/worker.py' 2>&1

  echo
  echo "== 4. WorkerBase 定义位置（昇腾的基类）=="
  docker exec "$CT" bash -lc '
    grep -rn "class WorkerBase" /vllm-workspace/vllm-ascend/ /vllm-workspace/vllm/vllm/ 2>/dev/null | head -5' 2>&1

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
