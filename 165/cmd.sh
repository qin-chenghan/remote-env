#!/usr/bin/env bash
# Agent: 每次覆盖以下标记区间。
# 本次：**只读**。打通 165 的 PMU 打点，最后确认两件事：
#   1) 四个 Worker_TP* 进程里，哪个线程是真正跑 vLLM 循环的主线程（看各线程的 CPU 时间与名字）；
#   2) 同时开一组两个事件（cycles + instructions），确认能在一组内取回两个值、不触发轮流计数。
#   顺带记录进程总线程数、整进程 CPU 时间，供后面算 CPU 利用率。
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
  echo "### script: 165 PMU 打点前最后确认（只读）"

  echo
  echo "== 0. 服务状态 =="
  docker ps --filter "name=$CT" --format '{{.Names}}\t{{.Status}}'
  docker exec "$CT" python3 -c "
import urllib.request
try: print('health', urllib.request.urlopen('http://127.0.0.1:8848/health', timeout=3).status)
except Exception as e: print('health fail', e)" 2>/dev/null

  echo
  echo "== 1. 四个 Worker_TP* 的线程构成 =="
  HZ=$(getconf CLK_TCK); echo "时钟滴答/秒 = $HZ"
  for tp in 0 1 2 3; do
    P=$(ps -eo pid,args | grep "VLLM::Worker_TP$tp" | grep -v grep | awk '{print $1}' | head -1)
    [ -n "$P" ] || { echo "Worker_TP$tp 未找到"; continue; }
    echo "-- Worker_TP$tp pid=$P 进程存活=$(ps -o etime= -p $P | tr -d ' ') --"
    # 进程合计 CPU
    awk -v hz="$HZ" '{printf "   进程合计: utime=%.1fs stime=%.1fs 线程数=%d\n", $14/hz, $15/hz, $20}' /proc/$P/stat 2>/dev/null
    # 各线程：按 CPU 时间排序，取前 4
    for t in /proc/$P/task/*; do
      tid=$(basename "$t")
      comm=$(cat "$t/comm" 2>/dev/null)
      awk -v tid="$tid" -v comm="$comm" -v hz="$HZ" \
        '{printf "%10.1f  tid=%-8s %s\n", ($14+$15)/hz, tid, comm}' "$t/stat" 2>/dev/null
    done | sort -rn | head -4 | sed 's/^/     cpu_s=/'
  done

  echo
  echo "== 2. 同时开一组两个事件（cycles + instructions）=="
  P0=$(ps -eo pid,args | grep "VLLM::Worker_TP0" | grep -v grep | awk '{print $1}' | head -1)
  echo "rank0 worker pid=$P0"
  if [ -n "${P0:-}" ]; then
    echo "-- 一组 2 个事件，采 2 秒 --"
    perf stat -p "$P0" \
      -e armv8_pmuv3_0/event=0x0011/,armv8_pmuv3_0/event=0x0008/ \
      -- sleep 2 2>&1 | grep -vE "^$|^Performance" | sed 's/  */ /g' | sed 's/^/   /'
    echo "-- 一组 5 个事件（正式采集用的事件组），采 2 秒 --"
    perf stat -p "$P0" \
      -e armv8_pmuv3_0/event=0x0011/,armv8_pmuv3_0/event=0x0008/,armv8_pmuv3_0/event=0x001b/,armv8_pmuv3_0/event=0x2012/,armv8_pmuv3_0/event=0x2011/ \
      -- sleep 2 2>&1 | grep -vE "^$|^Performance" | sed 's/  */ /g' | sed 's/^/   /'
    echo "-- 看是否有多路复用（括号里的百分比，低于 100% 即触发）--"
  fi

  echo
  echo "== 3. 主线程是否就是干活线程（看 2 秒内各线程是否都在跑）=="
  if [ -n "${P0:-}" ]; then
    echo "-- 采 2 秒期间，各线程 utime 增量（Δ 大的就是在干活的）--"
    declare -A before after
    for t in /proc/$P0/task/*; do tid=$(basename "$t"); before[$tid]=$(awk '{print $14+$15}' "$t/stat" 2>/dev/null); done
    sleep 2
    for t in /proc/$P0/task/*; do
      tid=$(basename "$t"); after[$tid]=$(awk '{print $14+$15}' "$t/stat" 2>/dev/null)
      d=$(( ${after[$tid]:-0} - ${before[$tid]:-0} ))
      [ "$d" -gt 0 ] && echo "   tid=$tid comm=$(cat $t/comm 2>/dev/null) Δ=$((d*10))ms"
    done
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
