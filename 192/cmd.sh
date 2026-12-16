#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。对比 192 容器与 32/203 标准的 HostConfig（ipc/shm/privileged/dev），判断需不需要对齐。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 容器 HostConfig + /dev/shm 实况"

  echo
  echo "===== 1. 192 corex5-py311 HostConfig ====="
  docker inspect corex5-py311 --format '
Privileged={{.HostConfig.Privileged}}
IpcMode={{.HostConfig.IpcMode}}
ShmSize={{.HostConfig.ShmSize}}
Devices={{range .HostConfig.Devices}}{{.PathOnHost}} {{end}}
Binds={{range .HostConfig.Binds}}{{.}} {{end}}
Runtime={{.HostConfig.Runtime}}
' 2>&1

  echo
  echo "===== 2. 容器内 /dev/shm 实测 ====="
  docker exec corex5-py311 bash -lc 'df -h /dev/shm; ls -ld /dev/shm; cat /proc/sys/kernel/shmmax 2>/dev/null'

  echo
  echo "===== 3. 宿主 /dev/shm ====="
  df -h /dev/shm 2>/dev/null | tail -1

  echo
  echo "===== 4. 判断 ====="
  echo "32/203 标准: --privileged, --ipc=host, /dev:/dev 全挂(自带宿主 shm)"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
