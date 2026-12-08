#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（仅新增一个镜像）** + 只读对照。
#   1) 只读：前端事件 0x2011/0x2012 在本机的计数情况——原始事件码与内核通用事件名各采一次，
#      判断 165 的 920（5250）上这两个事件是否存在、编号是否与 32 一致；
#   2) 写入：拉取 quay.io/ascend/vllm-ascend:v0.23.0-openeuler（约 16GB）。
#      Docker 数据目录已是 /home/docker（/home 分区剩 932G），不占根分区。
#      只新增镜像，不建容器、不改任何现有容器和 Docker 配置。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

PROXY=/home/qch/env/set_proxy.sh
IMAGE="${IMAGE:-quay.io/ascend/vllm-ascend:v0.23.0-openeuler}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 前端事件对照（只读）+ 拉取 ${IMAGE}（写入，仅新增镜像）"

  echo
  echo "== 1. 前端事件对照（只读，CPU 自旋）=="
  echo "-- 本机 PMU 与 CPU 型号 --"
  ls /sys/bus/event_source/devices/ | grep -E "armv8|arm_(spe|pmu)" | tr '\n' ' '; echo
  lscpu | grep -E "型号名称|BIOS 型号名称" | head -2
  echo "-- 内核通用事件名里与前端停顿相关的条目 --"
  perf list 2>/dev/null | grep -iE "stall|slot|frontend|backend" | sed 's/  */ /g' | head -12
  echo "-- 对同一自旋线程，逐个事件单独采 2 秒 --"
  W=$DIR/tmp/evcheck; rm -rf "$W"; mkdir -p "$W"
  python3 -c "
import time
t=time.time(); x=0
while time.time()-t<60: x+=1
" &
  SP=$!
  sleep 0.5
  TID=$(ps -o tid= -p "$SP" | tr -d ' ')
  echo "spin pid=$SP tid=$TID"
  for spec in \
      "raw_0x2011:armv8_pmuv3_0/event=0x2011/" \
      "raw_0x2012:armv8_pmuv3_0/event=0x2012/" \
      "raw_0x0011:armv8_pmuv3_0/event=0x0011/" \
      "name_stall_slot_frontend:stall_slot_frontend" \
      "name_stall_frontend:stall_frontend" \
      "name_stall_slot_backend:stall_slot_backend" \
      "name_stall_backend:stall_backend" \
      "name_stall_slot:stall_slot" ; do
    label=${spec%%:*}; ev=${spec#*:}
    res=$(perf stat -t "$TID" -e "$ev" -- sleep 2 2>&1 | grep -vE "^$|^#|^Performance" | head -1 | sed 's/  */ /g')
    printf '%-28s %s\n' "$label" "$res"
  done
  kill "$SP" 2>/dev/null; wait "$SP" 2>/dev/null
  rm -rf "$W"
  echo "-- 说明：raw 行为 0 且 name 行有读数，说明该事件在本机不存在或编号不同 --"

  echo
  echo "== 2. 拉取镜像（写入，仅新增）=="
  echo "-- 拉取前 --"
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' | grep -E "vllm-ascend:v0\.23" || echo "(本地无 v0.23 镜像)"
  df -h /home | tail -1
  (
    set +x
    # shellcheck disable=SC1090
    source "$PROXY"
    echo "-- 走代理拉取 --"
    if docker pull "$IMAGE"; then
      echo "PULL_OK $IMAGE"
    else
      echo "PULL_FAILED（代理方式），尝试不走代理直拉"
      unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
      docker pull "$IMAGE" && echo "PULL_OK_DIRECT $IMAGE" || echo "PULL_FAILED_DIRECT $IMAGE"
    fi
  )
  echo "-- 拉取后 --"
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' | grep -E "vllm-ascend:v0\.23" || echo "(仍无 v0.23 镜像)"
  df -h /home | tail -1
  df -h / | tail -1

  echo
  echo "### 完成：事件对照结果见上；镜像拉取结果见 PULL_OK / PULL_FAILED。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
