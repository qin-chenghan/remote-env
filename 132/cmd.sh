#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。上次鲁棒性检查因容器 cpu_moe 未运行失败（Container ... is not running），
#   先看容器状态/列表/镜像/挂载与 NPU 设备，确认它是否被停掉或改名。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 只读确认容器 cpu_moe 状态（上次 exec 报 not running）"
  echo

  echo "== 1. docker ps -a（名称/状态/镜像） =="
  timeout 30 docker ps -a --format '{{.Names}}\t{{.Status}}\t{{.Image}}' 2>&1 | head -60

  echo
  echo "== 2. cpu_moe 容器是否存在 =="
  timeout 30 docker inspect -f '{{.Name}} status={{.State.Status}} running={{.State.Running}} image={{.Config.Image}} started={{.State.StartedAt}} finished={{.State.FinishedAt}}' cpu_moe 2>&1 | head -5

  echo
  echo "== 3. cpu_moe 挂载/设备/特权（若存在） =="
  timeout 30 docker inspect -f '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{println}}{{end}}' cpu_moe 2>&1 | head -30
  timeout 30 docker inspect -f 'privileged={{.HostConfig.Privileged}} ipc={{.HostConfig.IpcMode}} shm={{.HostConfig.ShmSize}} devices={{len .HostConfig.Devices}}' cpu_moe 2>&1 | head -5

  echo
  echo "== 4. NPU 设备节点与占用 =="
  ls -l /dev/davinci* 2>&1 | head -12
  timeout 30 npu-smi info 2>&1 | sed -n 1,30p

  echo
  echo "== 5. /home/qch/moe-offload 构建产物还在？ =="
  ls -la /home/qch/moe-offload/work_cpu_only/package/cpu_moe_compute/_kernels*.so 2>&1 | head -2
  ls -la /home/qch/moe-offload/work_a7/package/cpu_moe_compute/_kernels*.so 2>&1 | head -2

  echo
  echo "### 完成：容器状态确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
