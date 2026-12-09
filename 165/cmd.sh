#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认手动给 165 的 vLLM 服务打 PMU 点的前提条件：
#   1) 服务与日志位置；从日志解析 rank 0 的 worker pid；
#   2) 该 pid 在宿主上是否可见、是不是主线程；
#   3) 逐个事件单独采 2 秒，确认 0x0011/0x0008/0x001b/0x2012 有读数、0x2011 的情况；
#   4) 找到 165 上换掉 0x2011 的候选事件（stall_frontend / if_is_stall 等）并试采。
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
  echo "### script: 165 手动打点前提确认（只读）"

  echo
  echo "== 1. 服务与日志 =="
  docker ps --filter "name=$CT" --format '{{.Names}}\t{{.Status}}'
  echo "-- 宿主上 vllm_serve.log 位置 --"
  ls -la /home/qch/vllm_serve.log 2>/dev/null || echo "(宿主看不到，在容器内)"
  echo "-- rank 0 的 worker 行 --"
  docker exec "$CT" bash -lc 'grep -E "\(Worker pid=[0-9]+\).*rank=" /home/qch/vllm_serve.log 2>/dev/null | head -8' 2>/dev/null | cut -c1-170

  echo
  echo "== 2. rank 0 的 pid 在宿主上是否可见 =="
  docker exec "$CT" bash -lc '
python3 - <<PY
import re
log = open("/home/qch/vllm_serve.log", errors="replace").read()
found = {}
for m in re.finditer(r"\(Worker pid=(\d+)\).*?\brank=(\d+)\b", log):
    found.setdefault(int(m.group(2)), int(m.group(1)))
print("rank->pid:", found)
PY' 2>/dev/null
  echo "-- 容器的 pid 命名空间是否与宿主相同（PidMode）--"
  docker inspect "$CT" --format 'PidMode={{.HostConfig.PidMode}}' 2>/dev/null

  echo
  echo "== 3. 逐个事件单独采 2 秒（采整个进程，验证事件可用）=="
  PID0=$(docker exec "$CT" bash -lc '
python3 - <<PY
import re
log = open("/home/qch/vllm_serve.log", errors="replace").read()
found = {}
for m in re.finditer(r"\(Worker pid=(\d+)\).*?\brank=(\d+)\b", log):
    found.setdefault(int(m.group(2)), int(m.group(1)))
print(found.get(0, ""))
PY' 2>/dev/null | tr -d '\r')
  echo "rank0 pid = ${PID0:-?}"
  if [ -n "${PID0:-}" ] && [ -d "/proc/$PID0" ]; then
    for ev in 0x0011 0x0008 0x001b 0x2011 0x2012 0x7005 0x7007 0x7008 0x7009; do
      line=$(perf stat -p "$PID0" -e "armv8_pmuv3_0/event=${ev}/" -- sleep 2 2>&1 | grep -E "^\s*[0-9]" | head -1 | sed 's/  */ /g')
      printf '  raw_%-8s %s\n' "$ev" "${line:-[无读数]}"
    done
    echo "-- 候选替代事件（用于替代缺失的 0x2011）--"
    for ev in stall_frontend stall_backend if_is_stall exe_stall_cycle fetch_bubble; do
      line=$(perf stat -p "$PID0" -e "$ev" -- sleep 2 2>&1 | grep -E "^\s*[0-9]" | head -1 | sed 's/  */ /g')
      err=$(perf stat -p "$PID0" -e "$ev" -- sleep 1 2>&1 | grep -iE "not supported|syntax error|invalid" | head -1)
      printf '  %-20s %s\n' "$ev" "${line:-$err}"
    done
  else
    echo "rank0 pid 在宿主不可见（PidMode 可能不是 host），无法直接 perf -p"
    echo "-- 容器内 perf 是否存在 --"
    docker exec "$CT" bash -lc 'command -v perf && perf --version' 2>&1 | head -2
  fi

  echo
  echo "### 完成：只读。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
