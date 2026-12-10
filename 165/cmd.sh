#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入（停旧服务、起新服务）**。用 perf_bench.sh 采 165 的 128/128，
#   与 32 完全同构：不插桩、perf -p 采 rank0 worker 主线程的硬件计数器。
#   启动用 run_vllm.sh（不带 litehost / 不带 worker-cls）。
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
  echo "### script: 165 perf 直采 128/128（不插桩，与 32 同构）"

  echo
  echo "== 0. 停旧服务 =="
  docker exec "$CT" bash -lc 'pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null; sleep 6; ps -ef | grep -c "[v]llm.entrypoints"' 2>&1 | tail -2

  echo
  echo "== 1. 跑 perf_bench =="
  # perf_bench 自己在容器里起服务；启动命令用 run_vllm.sh（无 litehost）
  bash /home/qch/tools/remote-env/165/pmu/perf_bench.sh \
    -c "$CT" -m /model/Qwen/Qwen3-32B-W8A8 -g 0,1,2,3 -p 8848 \
    -l "bash /home/qch/tools/remote-env/165/pmu/run_vllm.sh" \
    -i 128 -o 128 -r /home/qch/perf165_128 2>&1 | tail -40

  echo
  echo "== 2. 结果文件 =="
  ls -la /home/qch/perf165_128/ 2>/dev/null

  echo
  echo "### 完成。结果 /home/qch/perf165_128；日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
