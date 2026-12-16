#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。重建常驻容器，补 --ipc=host（对齐32/203，解决 /dev/shm 仅64M）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
TAG=corex5-py311:source-x86-20261105
NAME=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重建 $NAME 加 --ipc=host"

  echo
  echo "===== 1. 停删旧容器（仅此名）====="
  docker stop "$NAME" 2>&1 | tail -1
  docker rm "$NAME" 2>&1 | tail -1

  echo
  echo "===== 2. 重建（--privileged --ipc=host）====="
  docker run -d --name "$NAME" \
      --privileged \
      --ipc=host \
      --restart unless-stopped \
      -v /dev:/dev \
      -v /home:/home \
      -v /lib/modules:/lib/modules:ro \
      -v /usr/local/corex-5.0.0/lib64:/opt/corex-host:ro \
      -e LD_LIBRARY_PATH=/opt/corex-host:/usr/local/corex/lib64:/usr/local/openmpi/lib:/usr/local/lib \
      -e PATH=/usr/local/corex/bin:/usr/local/lib/python3.12/site-packages/bin:/usr/local/openmpi/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      --entrypoint /bin/bash \
      "$TAG" -c 'sleep infinity' 2>&1 | tail -3

  echo
  echo "===== 3. 验证 ipc/shm 与 GPU ====="
  docker inspect "$NAME" --format 'IpcMode={{.HostConfig.IpcMode}} ShmSize={{.HostConfig.ShmSize}} Privileged={{.HostConfig.Privileged}}' 2>&1
  echo "-- 容器内 /dev/shm --"
  docker exec "$NAME" bash -lc 'df -h /dev/shm | tail -1'
  echo "-- torch --"
  docker exec "$NAME" bash -lc 'python3 -c "import torch; print(\"count=\"+str(torch.cuda.device_count())); print(\"avail=\"+str(torch.cuda.is_available()))"' 2>&1 | head -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
