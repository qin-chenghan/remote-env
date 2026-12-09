#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。IPC 只有 0.62（32 上是 1.79），怀疑 165 上 raw 事件码语义不同或采错线程。
#   1) 自旋进程上对照 raw 0x0008 与内核标准名 instructions / inst_retired；
#   2) 在 rank0 worker 上做同样对照；
#   3) 采所有 Worker_TP* 的主线程，看是否每个都低，排除“只采到一个不干活的线程”；
#   4) 同时用 `perf stat` 的 -A/-C 视角确认计数对象。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 事件码语义对照（只读）"

  echo
  echo "== 1. 自旋进程：raw 与标准名对照 =="
  python3 -c "
import time
t=time.time(); x=0
while time.time()-t<25: x+=1
" & SP=$!
  sleep 0.5
  echo "-- raw 0x0011 / 0x0008 / 0x001b --"
  perf stat -p $SP -e armv8_pmuv3_0/event=0x0011/,armv8_pmuv3_0/event=0x0008/,armv8_pmuv3_0/event=0x001b/ -- sleep 2 2>&1 | grep -E "0x00" | sed 's/  */ /g'
  echo "-- 标准名 cycles / instructions / inst_retired --"
  perf stat -p $SP -e cycles,instructions,inst_retired -- sleep 2 2>&1 | grep -E "cycles|instructions|inst_retired" | sed 's/  */ /g'
  kill $SP 2>/dev/null; wait $SP 2>/dev/null

  echo
  echo "== 2. rank0 worker：raw 与标准名对照（空载）=="
  P=$(ps -eo pid,args | grep "VLLM::Worker_TP0" | grep -v grep | awk '{print $1}' | head -1)
  echo "Worker_TP0 pid=$P"
  if [ -n "${P:-}" ]; then
    echo "-- raw --"
    perf stat -p $P -e armv8_pmuv3_0/event=0x0011/,armv8_pmuv3_0/event=0x0008/,armv8_pmuv3_0/event=0x001b/ -- sleep 2 2>&1 | grep -E "0x00" | sed 's/  */ /g'
    echo "-- 标准名 --"
    perf stat -p $P -e cycles,instructions -- sleep 2 2>&1 | grep -E "cycles|instructions" | sed 's/  */ /g'
    echo "-- 采该进程的全部线程（-a 不适用，逐个 task 采主线程）--"
    for tp in 0 1 2 3; do
      PP=$(ps -eo pid,args | grep "VLLM::Worker_TP$tp" | grep -v grep | awk '{print $1}' | head -1)
      [ -n "$PP" ] || continue
      v=$(perf stat -p "$PP" -e cycles,instructions -- sleep 1 2>&1 | grep -E "instructions" | head -1 | sed 's/  */ /g')
      c=$(perf stat -p "$PP" -e cycles -- sleep 1 2>&1 | grep -E "cycles" | head -1 | sed 's/  */ /g')
      printf '  TP%s pid=%-8s %s | %s\n' "$tp" "$PP" "$c" "$v"
    done
  fi

  echo
  echo "== 3. 事件码在 sysfs 里的登记（确认 0x0008 是否等于 instructions）=="
  for code in 0x0008 0x0011 0x001b; do
    echo "-- $code --"
    grep -rl "event=0x$(echo $code | sed 's/0x//')" /armv8_pmuv3_0 2>/dev/null | head -1
    python3 -c "
import glob, os
for d in glob.glob('/sys/bus/event_source/devices/armv8_pmuv3_0/events/*'):
    try:
        v = open(os.path.join(d,'event')).read().strip()
    except Exception:
        continue
    if v.lower() in ('$code', '$(echo $code | sed 's/0x//')'):
        print('   ', os.path.basename(d), '=', v)
" 2>/dev/null
  done

  echo
  echo "### 完成：只读。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
