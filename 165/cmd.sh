#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。绕开 litehost，直接用 perf 看 host 线程时间分布：
#   1) 服务是否在跑（不在就退出，不重启）；
#   2) 对 rank0 主线程 + release_thread 各采 10 秒，看时间花在哪；
#   3) 输出：用户态/内核占比、最热函数、syscall 分布。
#   目的：不依赖插桩，直接回答"IPC 低是因为在等还是因为代码重"。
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
  echo "### script: perf 直采，不用 litehost（只读）"

  P=$(ps -eo pid,args | grep "VLLM::Worker_TP0" | grep -v grep | awk '{print $1}' | head -1)
  echo "rank0 worker pid=${P:-未找到}"
  [ -n "${P:-}" ] || { echo "!! 服务不在跑"; exit 1; }

  echo
  echo "== 1. 后台发 128/128 请求 =="
  docker exec -d "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len 128 --random-output-len 128 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42" > /tmp/b.log 2>&1
  sleep 10

  echo
  echo "== 2. 采主线程（VLLM::Worker_TP0）10 秒 =="
  perf stat -p "$P" -e task-clock,cycles,instructions,branches,branch-misses,context-switches -- sleep 10 2>&1 | grep -E "task-clock|cycles|instructions|branches|context|insn per|seconds" | sed 's/  */ /g'

  echo
  echo "== 3. 主线程的热点函数 =="
  timeout 40 perf record -p "$P" -g -F 999 -o /tmp/lh_m.data -- sleep 10 2>&1 | tail -2
  perf report -i /tmp/lh_m.data --stdio --no-children -g none --percent-limit 0.8 2>/dev/null | grep -vE "^#|^$" | head -20

  echo
  echo "== 4. release_thread 在哪等 =="
  RT=$(ps -eo pid,tid,args 2>/dev/null | awk -v p="$P" '$1==p' | head -1)
  # 用 perf 采整个进程的线程，按 comm 过滤 release_thread
  perf report -i /tmp/lh_m.data --stdio --no-children -g none 2>/dev/null | grep -i "release_thread" | head -10

  echo
  echo "== 5. 用户态 vs 内核态占比 =="
  perf report -i /tmp/lh_m.data --stdio --no-children -g none 2>/dev/null | awk '/kernel.kallsyms/{k+=$1} /lib.*\.so|python/{u+=$1} END{printf "  内核: %s  用户态(so/py): %s\n", k, u}' 

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
