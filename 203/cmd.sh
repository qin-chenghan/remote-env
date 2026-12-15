#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：确认 corex 容器与容器内解释器，为建 final_base 脚本做准备。"

  echo
  echo "== 1. 全部容器 =="
  docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>&1 | head -20

  echo
  echo "== 2. corex 容器内解释器与 venv =="
  for c in $(docker ps --format '{{.Names}}' 2>/dev/null); do
    h=$(docker exec "$c" bash -lc 'ls -d /opt/corex311 /opt/corex311-cpython-vllm 2>/dev/null | tr "\n" " "' 2>/dev/null)
    if [ -n "$h" ]; then
      echo "-- 容器 $c: $h"
      docker exec "$c" bash -lc '
        for p in /opt/corex311 /opt/corex311-cpython-vllm; do
          [ -x "$p/bin/python3" ] && echo "   $p -> $($p/bin/python3 -V 2>&1)"
        done
        echo "   mount /home/qch: $([ -d /home/qch/scripts/litehost_perf ] && echo yes || echo no)"
        echo "   mount /home/hc: $([ -d /home/hc/modules/Qwen3-32B-W8A8 ] && echo yes || echo no)"
        echo "   /dev/iluvatar*: $(ls /dev/iluvatar* 2>/dev/null | tr "\n" " ")"
        echo "   ixsys: $(ls -l /usr/local/corex/bin/ixsys 2>/dev/null || echo none)"
      ' 2>&1 | head -12
    fi
  done

  echo
  echo "== 3. GPU NUMA 归属（绑核依据）=="
  for d in 0 1 2 3; do
    f=$(ls -d /sys/bus/pci/devices/*/ 2>/dev/null | while read -r p; do
      if [ -e "$p/iluvatar" ] || grep -ql iluvatar "$p/vendor" 2>/dev/null; then :; fi
    done)
    :
  done
  for d in /dev/iluvatar[0-3]; do
    [ -e "$d" ] || continue
    base=$(basename "$d")
    numa=$(cat "/sys/class/iluvatar/$base/device/numa_node" 2>/dev/null || echo "?")
    echo "  $base -> numa_node=$numa"
  done
  echo "-- 系统 NUMA 布局 --"
  lscpu 2>/dev/null | grep -E 'NUMA node[0-9]+ CPU' | head -8

  echo
  echo "== 4. 现有 base 脚本的调用方式（历史驱动脚本）=="
  ls -la /home/qch/scripts/*.sh 2>/dev/null | head -10
  echo "-- timeline.sh 里的调用模式 --"
  grep -nE 'docker exec|bash .*vllmBench' /home/qch/scripts/timeline.sh 2>/dev/null | head -6

  echo
  echo "== 5. litehost toolkit 的 liblitehost.so 架构 =="
  file /home/qch/scripts/litehost_perf/liblitehost.so 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
