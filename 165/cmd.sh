#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 165 的 vllm-ascend 容器里查 profiler 实现：
#   1) profile/activities 相关代码
#   2) worker 里如何构造 profiler
#   3) 是否有专门的 trace/profiler 文档或脚本
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-vllm-deepseek}"

{
  echo "### server: 165 (只读)  container=$CT"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  echo
  echo "== vllm_ascend 包位置 =="
  docker exec "$CT" bash -lc 'python3 -c "import vllm_ascend,os;print(os.path.dirname(vllm_ascend.__file__))" 2>&1'

  echo
  echo "== 搜 profiler activities =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm_ascend,os;print(os.path.dirname(vllm_ascend.__file__))" 2>/dev/null)
    grep -rn "ProfilerActivity\|activities=\|experimental_config\|profiler_level" "$SP" 2>/dev/null | head -40
  '

  echo
  echo "== worker 里的 profile 方法 =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm_ascend,os;print(os.path.dirname(vllm_ascend.__file__))" 2>/dev/null)
    grep -rln "def profile" "$SP" 2>/dev/null | head
    for f in $(grep -rln "def profile" "$SP" 2>/dev/null | head -3); do
      echo "----- $f -----"
      grep -n "def profile" -A 30 "$f"
    done
  '

  echo
  echo "== torch_npu 的 ProfilerActivity =="
  docker exec "$CT" bash -lc 'python3 - <<PY
import torch_npu, torch
try:
    import torch_npu.profiler as p
    print("torch_npu.profiler.ProfilerActivity:", list(p.ProfilerActivity.__members__.keys()))
except Exception as e:
    print("torch_npu.profiler import failed:", repr(e))
print("torch.profiler.ProfilerActivity:", list(torch.profiler.ProfilerActivity.__members__.keys()))
print("torch_npu version:", getattr(torch_npu, "__version__", "?"))
PY'

} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
