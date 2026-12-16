#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认：多流(itr_multi_compute_engine)、buffer size(UMD_*) 生效性；绑核的 NUMA/核段。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：多流/buffer size 有效性 + 绑核 NUMA"

  echo
  echo "===== 1. 多流：itr_multi_compute_engine 当前值 ====="
  cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>&1
  echo "-- 所有 iluvatar 模块参数 --"
  ls /sys/module/iluvatar/parameters/ 2>/dev/null | head -20
  echo "-- 各参数值（挑相关）--"
  for p in itr_multi_compute_engine itr_multi_stream; do
    f=/sys/module/iluvatar/parameters/$p
    [ -r "$f" ] && echo "$p=$(cat $f 2>/dev/null)"
  done
  echo "-- dmesg 里 multi engine 相关 --"
  dmesg 2>/dev/null | grep -iE 'multi.*(engine|stream|compute)' | tail -5 || echo "dmesg 无相关"

  echo
  echo "===== 2. buffer size：driver 是否读 UMD_MAXCOMMANDBUFFER* ====="
  for f in /usr/local/corex-5.0.0/lib64/libcuda.so.1; do
    echo "-- $f --"
    strings -a "$f" 2>/dev/null | grep -E 'UMD_MAXCOMMANDBUFFER|UMD_MAX|MULTI.*(STREAM|ENGINE)' | sort -u | head -10
  done

  echo
  echo "===== 3. 多流/buffer env 是否会被容器/宿主的 vLLM 进程继承 ====="
  echo "（静态检查：这两项在 32 脚本里是服务端 env，看宿 env/默认）"
  echo "UMD_MAXCOMMANDBUFFERNUMBER(host env)=${UMD_MAXCOMMANDBUFFERNUMBER:-未设}"
  echo "UMD_MAXCOMMANDBUFFERSIZE(host env)=${UMD_MAXCOMMANDBUFFERSIZE:-未设}"
  echo "-- 容器 corex5-py311 里的 env --"
  docker exec corex5-py311 bash -lc 'echo "UMD_MAXCOMMANDBUFFERNUMBER=${UMD_MAXCOMMANDBUFFERNUMBER:-未设}"; echo "UMD_MAXCOMMANDBUFFERSIZE=${UMD_MAXCOMMANDBUFFERSIZE:-未设}"' 2>&1 | head -5

  echo
  echo "===== 4. 绑核：CPU 拓扑（socket/NUMA/兄弟线程）====="
  echo "-- lscpu -e 摘要（前 8 + 后 8 行）--"
  lscpu -e=CPU,NODE,SOCKET,CORE,ONLINE 2>/dev/null | head -6
  lscpu -e=CPU,NODE,SOCKET,CORE,ONLINE 2>/dev/null | tail -8
  echo "-- node1 的 CPU 列表（GPU 在 node1）--"
  cat /sys/devices/system/node/node1/cpulist 2>/dev/null
  echo "-- 每核的 sibling（看是否 SMT 兄弟对）--"
  for c in 64 65 192 193 238 240 255; do
    s=$(cat /sys/devices/system/cpu/cpu$c/topology/thread_siblings_list 2>/dev/null)
    echo "cpu$c siblings=$s"
  done
  echo "-- 4 卡 NUMA --"
  for b in $(lspci -D 2>/dev/null | grep -iE '1e3e' | awk '{print $1}'); do
    echo "$b numa=$(cat /sys/bus/pci/devices/$b/numa_node 2>/dev/null)"
  done
  echo "-- 当前是否有 CPU 被其它进程占用（top 5 %CPU）--"
  ps -eo psr=,pcpu=,comm= --sort=-pcpu 2>/dev/null | head -6
  echo "-- loadavg --"; cat /proc/loadavg 2>/dev/null

  echo
  echo "===== 5. litehost_perf 位置 + performance-env.sh（原版常态配置）====="
  ls -ld /home/qch/scripts/litehost_perf /home/qch/env/litehost_perf 2>/dev/null
  for f in /home/qch/scripts/litehost_perf/performance-env.sh /home/qch/env/litehost_perf/performance-env.sh; do
    [ -f "$f" ] && { echo "-- $f --"; cat "$f"; }
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
