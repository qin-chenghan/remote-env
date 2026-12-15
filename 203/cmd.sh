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
  echo "### 本轮只读：确认 203 跑 vLLM 的容器/解释器/工具包调用方式。"

  echo
  echo "== 1. 容器列表（全部，含已停止）=="
  docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>&1 | head -15
  echo "-- 是否有 docker --"
  which docker 2>&1

  echo
  echo "== 2. 宿主 vs 容器内 /opt/corex311 =="
  ls -d /opt/corex311 2>&1
  for c in $(docker ps --format '{{.Names}}' 2>/dev/null | head -5); do
    echo "-- 容器 $c --"
    docker exec "$c" bash -lc 'ls -d /opt/corex311 /opt/corex311-cpython-vllm 2>/dev/null; for p in /opt/corex311 /opt/corex311-cpython-vllm; do [ -x "$p/bin/python3" ] && echo "  $p -> $($p/bin/python3 -V 2>&1)"; done' 2>&1 | head -6
  done

  echo
  echo "== 3. 上次 base 是怎么调起来的（历史命令）=="
  grep -rn 'docker exec' /home/qch/scripts/litehost_perf/*.sh 2>/dev/null | head -5
  echo "-- 驱动脚本 --"
  ls /home/qch/scripts/*.sh /home/qch/*.sh 2>/dev/null | head -10

  echo
  echo "== 4. HOME 与工作目录习惯 =="
  echo "HOME=$HOME  PWD=$(pwd)"
  ls -d /home/qch/scripts/litehost_perf/vllmBench 2>&1

  echo
  echo "== 5. 模型路径在容器内可见吗 =="
  for c in $(docker ps --format '{{.Names}}' 2>/dev/null | head -5); do
    echo "-- 容器 $c --"
    docker exec "$c" bash -lc 'ls -d /home/hc/modules/Qwen3-32B-W8A8 2>&1 | head -2' 2>&1 | head -2
  done

  echo
  echo "== 6. 显卡与 NUMA 对应（绑核依据）=="
  /usr/local/corex/bin/ixsmi 2>/dev/null | head -12
  for i in 0 1 2 3; do
    n=$(cat /sys/class/drm/*/device/numa_node 2>/dev/null | head -4 | tr '\n' ' ')
  done
  echo "iluvatar 设备 numa:"
  for d in /dev/iluvatar[0-3]; do
    n=$(readlink -f /sys/class/iluvatar/$(basename "$d")/device/numa_node 2>/dev/null)
    [ -n "$n" ] && echo "  $d -> node $(cat "$n" 2>/dev/null)"
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
