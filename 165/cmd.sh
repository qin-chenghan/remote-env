#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 165 vllm-ascend 版本的 profiler 支持状况。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-vllm-deepseek}"
SP=/vllm-workspace/vllm-ascend

{
  echo "### server: 165 (只读)  container=$CT"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  echo
  echo "== 版本 =="
  docker exec "$CT" bash -lc 'python3 -c "import vllm_ascend;print(getattr(vllm_ascend,\"__version__\",\"?\"))" 2>/dev/null; pip show vllm-ascend 2>/dev/null | head -3; pip show vllm 2>/dev/null | head -3'

  echo
  echo "== 包结构 =="
  docker exec "$CT" bash -lc "ls $SP/vllm_ascend/ 2>&1"

  echo
  echo "== 有没有 profiler 目录 =="
  docker exec "$CT" bash -lc "ls -la $SP/vllm_ascend/profiler 2>&1 | head"

  echo
  echo "== 全局搜 profiler 关键字（限定 vllm_ascend）=="
  docker exec "$CT" bash -lc "grep -rniE 'profiler|ProfilerActivity' $SP/vllm_ascend/ --include='*.py' -l 2>/dev/null | head -20"

  echo
  echo "== worker 类继承 =="
  docker exec "$CT" bash -lc "grep -rn 'class NPUWorker' -A 5 $SP/vllm_ascend/ 2>/dev/null | head -20"

  echo
  echo "== 主仓 vllm 的 profiler 封装 =="
  docker exec "$CT" bash -lc 'python3 -c "import vllm,os;print(os.path.dirname(vllm.__file__))" 2>/dev/null' | tr -d '\r' | while read -r VLLM_DIR; do
    [ -n "$VLLM_DIR" ] || continue
    echo "vllm dir: $VLLM_DIR"
    docker exec "$CT" bash -lc "grep -n 'TorchProfilerActivity =' -A 8 $VLLM_DIR/profiler/wrapper.py 2>&1 | head -14"
    docker exec "$CT" bash -lc "grep -n 'activities=' $VLLM_DIR/v1/worker/gpu_worker.py 2>&1 | head -5"
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
