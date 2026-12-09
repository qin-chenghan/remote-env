#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。取 NPUWorker.execute_model 的完整源码，为写适配层做准备。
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
  echo "### script: 取 NPUWorker.execute_model 完整源码（只读）"
  echo
  echo "== 完整方法（611 行起到下一个 def 之前）=="
  docker exec "$CT" python3 - <<'PY' 2>&1
import re
p = "/vllm-workspace/vllm-ascend/vllm_ascend/worker/worker.py"
src = open(p).read().splitlines()
start = None
for i, l in enumerate(src):
    if re.match(r"\s{4}def execute_model\(", l):
        start = i
        break
if start is None:
    print("NOT FOUND")
else:
    indent = len(src[start]) - len(src[start].lstrip())
    out = [f"{start+1}: {src[start]}"]
    for j in range(start+1, len(src)):
        line = src[j]
        if line.strip() and (len(line) - len(line.lstrip())) <= indent and re.match(r"\s*def ", line):
            break
        out.append(f"{j+1}: {line}")
    print("\n".join(out))
PY
  echo
  echo "== NPUWorker 的 __init__ 与关键属性 =="
  docker exec "$CT" bash -lc '
    grep -nE "def __init__|self\._pp_send_work|self\.profiler|class NPUWorker" /vllm-workspace/vllm-ascend/vllm_ascend/worker/worker.py | head -12' 2>&1
  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
