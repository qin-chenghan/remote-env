#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（重启服务）。用 perf -t 只采主线程重采 128/128，
#   排除昇腾运行库的 RT_RECYCLE_0 等后台线程，与天数的 vdso 主线程口径对齐。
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
  echo "### script: 165 perf -t 只采主线程，重采 128/128"

  echo
  echo "== 0. 停旧服务 =="
  for p in $(pgrep -x python3 2>/dev/null); do
    if tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q "vllm.entrypoints.openai.api_server"; then
      docker exec "$CT" bash -lc "kill $p 2>/dev/null" || true
    fi
  done
  docker exec "$CT" bash -lc '
    for p in $(pgrep -f "vllm.entrypoints.openai.api_server" 2>/dev/null); do kill $p 2>/dev/null; done
    sleep 6; ps -ef | grep -c "[v]llm.entrypoints"' 2>&1 | tail -1

  echo
  echo "== 1. 跑 perf_bench（-t 主线程）=="
  bash /home/qch/tools/remote-env/165/pmu/perf_bench.sh \
    -c "$CT" -m /model/Qwen/Qwen3-32B-W8A8 -g 0,1,2,3 -p 8848 \
    -l "bash /home/qch/tools/remote-env/165/pmu/run_vllm.sh" \
    -i 128 -o 128 -r /home/qch/perf165_main 2>&1 | tail -30

  echo
  echo "== 2. 原始 counter =="
  cat /home/qch/perf165_main/perf_stat.txt 2>/dev/null

  echo
  echo "### 完成。结果 /home/qch/perf165_main；日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
