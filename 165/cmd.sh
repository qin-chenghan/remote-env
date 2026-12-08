#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**（另有一个不占 NPU 的 CPU 自检）。搭 vLLM 0.23 环境前的确认 + PMU 采集器自检：
#   1) Docker 数据根目录在哪个分区（/ 只剩 11G，镜像约 16GB，须确认不会撑满根分区）；
#   2) 代理脚本可用性（只列变量名，不打印内容）；
#   3) vllm-ascend:v0.23.0 镜像是否已在本地、驱动与 CANN 版本；
#   4) PMU 采集器自检：在宿主对一个 CPU 自旋线程开 5 个事件，验证定位/启停/读数/汇总。
# 不建容器、不拉镜像、不改任何现有容器、不占 NPU。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

PROXY=/home/qch/env/set_proxy.sh

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 vLLM 0.23 环境前置确认 + PMU 采集器自检（只读）"

  echo
  echo "== 1. 磁盘与 Docker 数据目录 =="
  df -h / /home 2>&1
  echo "-- docker data-root --"
  docker info --format 'DockerRootDir={{.DockerRootDir}} Driver={{.Driver}}' 2>&1
  cat /etc/docker/daemon.json 2>/dev/null || echo "(无 /etc/docker/daemon.json)"
  echo "-- 现有镜像占用 --"
  docker system df 2>&1 | head -6

  echo
  echo "== 2. 代理脚本 =="
  ls -l "$PROXY" 2>&1
  grep -oE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' "$PROXY" 2>/dev/null | tr -d ' =' | sort -u

  echo
  echo "== 3. vllm-ascend 镜像 / 驱动 =="
  echo "-- 本地已有的 vllm-ascend 0.23 镜像 --"
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' | grep -E "vllm-ascend:v0\.23" || echo "(本地无 v0.23 镜像)"
  echo "-- 驱动 / CANN --"
  grep -E "^(Version|compatible_version_fw)=" /usr/local/Ascend/driver/version.info 2>/dev/null
  ls -d /usr/local/Ascend/ascend-toolkit/*/ 2>/dev/null | tr '\n' ' '; echo
  echo "-- NPU 占用 --"
  timeout 20 npu-smi info 2>&1 | grep -E "^\| [0-7] |No running processes" | head -16

  echo
  echo "== 4. PMU 采集器自检（CPU 自旋，不占 NPU）=="
  W=$DIR/pmu/selftest; rm -rf "$W"; mkdir -p "$W"
  python3 -c "
import time
t=time.time(); x=0
while time.time()-t<15: x+=1
" &
  SP=$!
  sleep 0.5
  printf '(Worker pid=%s) INFO [parallel_state.py] world_size=4 rank=0 local_rank=0\n' "$SP" > "$W/server.log"
  echo "-- start --"
  python3 "$DIR/pmu/pmu_collect.py" start --out "$W" --server-log "$W/server.log"; echo "rc=$?"
  sleep 3
  echo "-- stop --"
  python3 "$DIR/pmu/pmu_collect.py" stop --out "$W"; echo "rc=$?"
  echo "-- report --"
  python3 "$DIR/pmu/pmu_collect.py" report --out "$W" 2>&1 | head -30
  cp "$W/pmu_result.json" "$W/pmu_bs8_in128_out128.json"
  echo "-- summary --"
  python3 "$DIR/pmu/pmu_summary.py" "$W" 2>&1
  kill "$SP" 2>/dev/null; wait "$SP" 2>/dev/null
  echo "-- error 文件（应为空）--"
  cat "$W/counts.error" 2>/dev/null || echo "(无错误)"
  rm -rf "$W"

  echo
  echo "### 完成：只读确认 + CPU 自检；未建容器、未拉镜像、未改任何现有容器。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
