#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。创建常驻容器 corex5-py311（privileged + 挂载，restart unless-stopped）。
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
  echo "### 写入：创建常驻容器 $NAME"

  echo
  echo "===== 1. 是否已有同名容器 ====="
  ex=$(docker ps -a --format '{{.Names}}' | grep -x "$NAME" || true)
  if [ -n "$ex" ]; then
    echo "已存在同名容器，先停并删（仅此名，不碰别人）"
    docker stop "$NAME" 2>&1 | tail -1
    docker rm "$NAME" 2>&1 | tail -1
  else
    echo "无同名容器"
  fi

  echo
  echo "===== 2. 创建并启动 ====="
  docker run -d --name "$NAME" \
      --privileged \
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
  echo "===== 3. 状态确认 ====="
  docker ps --format '{{.Names}} | {{.Image}} | {{.Status}}' | grep "$NAME"
  echo "-- 容器内自检 --"
  docker exec "$NAME" bash -lc '
    echo "PY: $(python3 -V 2>&1)";
    python3 -c "import torch; print(\"count=\"+str(torch.cuda.device_count())); print(\"avail=\"+str(torch.cuda.is_available())); print(torch.cuda.get_device_name(0))" 2>&1 | head -6;
    python3 -c "import vllm; print(\"vllm \"+vllm.__version__)" 2>&1 | head -3;
    ls /dev/iluvatar* | head
  ' 2>&1 | head -20

  echo
  echo "===== 4. restart 策略 / 开机自启 ====="
  docker inspect "$NAME" --format 'RestartPolicy={{.HostConfig.RestartPolicy.Name}} Privileged={{.HostConfig.Privileged}}' 2>&1
  echo "-- docker 服务是否 enabled（决定开机能否自启）--"
  systemctl is-enabled docker 2>/dev/null || true
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
