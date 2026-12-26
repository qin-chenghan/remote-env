#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。235 硬件对齐复查（补充项）：
#   1) 根端口 / 桥的 LnkCtl（ASPM、RCB）与 GPU 侧对齐；
#   2) 12-25 TP2 测量窗口内是否有他人任务运行（残留进程状态 + 目录时间）；
#   3) dmesg 里的 PCIe/iluvatar 异常。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 硬件对齐复查（补充项）"
  echo

  echo "===== 1. 根端口 LnkCtl / RCB / ASPM ====="
  for pl in 20:10.0 a0:08.0; do
    echo "-- root port $pl"
    lspci -vv -s "$pl" 2>/dev/null | grep -E "LnkCap:|LnkSta:|LnkCtl:|ACSCtl:|MaxPayload|MaxReadReq" | head -8
  done
  echo

  echo "===== 2. 所有 GPU 路径桥的 LnkCtl ====="
  for b in 27:00.0 28:00.0 28:04.0 29:00.0 2a:00.0 2c:00.0 2d:00.0 \
           a1:00.0 a2:00.0 a2:04.0 a3:00.0 a4:00.0 a6:00.0 a7:00.0; do
    printf "%-10s %s\n" "$b" "$(lspci -vv -s "$b" 2>/dev/null | grep -E '^[[:space:]]+LnkCtl:' | head -1 | sed 's/^[[:space:]]*//')"
  done
  echo

  echo "===== 3. 他人残留进程（z00992651）状态 ====="
  ps -eo pid,ppid,lstart,etime,stat,pcpu,pmem,args --sort=pid 2>/dev/null | grep -E 'kperf_watcher|vllmBench_lite\.sh|vllmBench_lite |litehost_case_20261224' | grep -v grep | cut -c1-220
  echo "-- 该进程的 /proc 状态 --"
  for p in $(pgrep -f 'kperf_watcher|vllmBench_lite\.sh' 2>/dev/null); do
    [ -r "/proc/$p/status" ] || continue
    echo "-- pid=$p"
    grep -E '^(Name|State|PPid|Threads|voluntary)' "/proc/$p/status" 2>/dev/null
    echo "wchan: $(cat /proc/$p/wchan 2>/dev/null)"
    echo "cmdline: $(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | cut -c1-200)"
  done
  echo "-- 最近修改的 litehost 目录（看是否有活动）--"
  ls -lt --time-style=long-iso /home/z00992651/vllmBench/ 2>/dev/null | head -8
  echo

  echo "===== 4. 近 3 天有否大负载（CPU 负载 / 其他用户进程） ====="
  uptime
  echo "-- 当前 top CPU 进程 --"
  ps -eo pid,pcpu,etime,args --sort=-pcpu 2>/dev/null | head -12 | cut -c1-160
  echo

  echo "===== 5. dmesg 里 PCIe / iluvatar 异常 ====="
  dmesg 2>/dev/null | grep -iE 'iluvatar|AER|pcie.*error|link is down|timeout' | tail -20
  echo

  echo "===== 6. 当前 GPU 时钟/功耗（采样 3 次，间隔 1s，空闲态）====="
  for i in 1 2 3; do
    ixsmi --query-gpu=index,clocks.sm,clocks.mem,power.draw,pstate --format=csv,noheader 2>&1 | head -6
    echo "--"
    sleep 1
  done

  echo "### 完成：235 硬件对齐复查"
} 2>&1 | tee "$OUT"
