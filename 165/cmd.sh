#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。为把 litehost 的窗口控制接到昇腾，摸清 vLLM-ascend 的 worker 结构：
#   1) 昇腾的 worker 类在哪、继承链如何；
#   2) execute_model 的实现与 annotate_profile 是否存在；
#   3) 找到与天数 litehost 对应的可插入点（每步 execute_model 的外层）。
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
  echo "### script: 摸清昇腾 worker 结构（只读）"

  echo
  echo "== 1. vllm_ascend 里的 worker 类 =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm_ascend,os;print(os.path.dirname(vllm_ascend.__file__))" 2>/dev/null)
    echo "vllm_ascend: $SP"
    grep -rln "class .*Worker" "$SP/worker" 2>/dev/null | head -5
    echo "-- 类定义 --"
    grep -rnE "^class .*Worker" "$SP/worker" 2>/dev/null | head -8
  ' 2>&1 | head -20

  echo
  echo "== 2. vLLM 主包里 Worker 与 annotate_profile =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm,os;print(os.path.dirname(vllm.__file__))" 2>/dev/null)
    echo "vllm: $SP"
    echo "-- v1/worker/gpu_worker.py 的 Worker 类 --"
    grep -nE "^class Worker" "$SP/v1/worker/gpu_worker.py" 2>/dev/null | head -3
    echo "-- annotate_profile 定义与引用 --"
    grep -rn "annotate_profile" "$SP" 2>/dev/null | head -8
  ' 2>&1 | head -20

  echo
  echo "== 3. execute_model 的结构（找可插入的外层位置）=="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm,os;print(os.path.dirname(vllm.__file__))" 2>/dev/null)
    F="$SP/v1/worker/gpu_worker.py"
    echo "文件: $F"
    grep -nE "def execute_model|def sample_tokens|annotate_profile|self.model_runner.execute_model" "$F" | head -12
    echo "-- annotate_profile 上下文内容 --"
    grep -n -A12 "def annotate_profile" "$F" | head -20
  ' 2>&1 | head -30

  echo
  echo "== 4. vllm_ascend 是否覆盖了 execute_model =="
  docker exec "$CT" bash -lc '
    SP=$(python3 -c "import vllm_ascend,os;print(os.path.dirname(vllm_ascend.__file__))" 2>/dev/null)
    grep -rn "def execute_model" "$SP" 2>/dev/null | head -5
  ' 2>&1 | head -10

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
