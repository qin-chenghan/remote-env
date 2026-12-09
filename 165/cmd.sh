#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。S 可能漏拦，导致等待被算进 H。用 perf 采样 host 线程，
#   直接看 decode 期间时间花在哪些函数上，找出真正的等待点（而不是继续猜该拦哪个 API）。
#   服务若在跑就直接采；不在跑则报错退出，不重启。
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
  echo "### script: perf 采样 host 线程，找真正的等待点（只读）"

  echo
  echo "== 0. 服务与 rank0 进程 =="
  docker exec "$CT" python3 -c "
import urllib.request
print('health', urllib.request.urlopen('http://127.0.0.1:8848/health',timeout=3).status)" 2>&1 | tail -1
  P=$(ps -eo pid,args | grep "VLLM::Worker_TP0" | grep -v grep | awk '{print $1}' | head -1)
  echo "rank0 worker pid=${P:-未找到}"
  if [ -z "${P:-}" ]; then echo "!! 服务不在运行，退出"; exit 1; fi

  echo
  echo "== 1. 后台发请求，同时 perf record 采样 =="
  docker exec -d "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 200 --num-warmups 8 --max-concurrency 8 \
  --dataset-name random --random-input-len 128 --random-output-len 128 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42" > /tmp/bench_perf.log 2>&1
  sleep 12

  echo "-- perf record（10 秒，用户态调用栈）--"
  perf record -p "$P" -g -F 999 --call-graph dwarf -o /tmp/lh_perf.data -- sleep 10 2>&1 | tail -3
  echo "-- perf report 里耗时最长的函数 --"
  perf report -i /tmp/lh_perf.data --stdio --no-children -g none --percent-limit 1 2>/dev/null | grep -vE "^#|^$" | head -30

  echo
  echo "== 2. 只看 libascendcl 的占比 =="
  perf report -i /tmp/lh_perf.data --stdio --no-children -g none 2>/dev/null | grep -iE "ascendcl|aclrt|npu" | head -15

  echo
  echo "== 3. 调用栈里谁在等（按父函数聚合）=="
  perf report -i /tmp/lh_perf.data --stdio --no-children -g caller 2>/dev/null | grep -vE "^#|^$" | head -25

  echo
  echo "### 完成：只读。perf 数据 /tmp/lh_perf.data；日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
