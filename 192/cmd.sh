#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(tag + 起容器验证)**。给 load 进来的镜像打 tag，并起容器验证 torch 认卡。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

IMG=438486a0cac3
TAG=corex5-py311:source-x86-20261105

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：docker tag + 起容器验证"

  echo
  echo "===== 1. 打 tag ====="
  docker tag "$IMG" "$TAG" 2>&1 && echo "tag OK: $IMG -> $TAG"
  docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' | grep -i corex

  echo
  echo "===== 2. 起临时容器验证 torch 认卡（按 203 容器的挂载/env）====="
  docker run --rm \
      --device=/dev/iluvatar0 --device=/dev/iluvatar1 --device=/dev/iluvatar2 --device=/dev/iluvatar3 \
      -v /dev:/dev -v /home:/home -v /lib/modules:/lib/modules:ro \
      -v /usr/local/corex-5.0.0/lib64:/opt/corex-host:ro \
      -e LD_LIBRARY_PATH=/opt/corex-host:/usr/local/corex/lib64:/usr/local/openmpi/lib:/usr/local/lib \
      -e PATH=/opt/corex311/bin:/usr/local/corex/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      --entrypoint /bin/bash "$TAG" -lc '
        echo "PY: $(which python3) / $(python3 -V 2>&1)";
        echo "--- torch ---";
        /opt/corex311/bin/python -c "import torch; print(\"device_count=\"+str(torch.cuda.device_count())); print(torch.cuda.get_device_name(0) if torch.cuda.is_available() else \"cuda NOT available\")" 2>&1 | head -10;
        echo "--- vllm ---";
        /opt/corex311/bin/python -c "import vllm; print(\"vllm \"+vllm.__version__)" 2>&1 | head -5;
      ' 2>&1 | head -40

  echo
  echo "===== 3. 镜像 entrypoint/默认 cmd ====="
  docker inspect "$TAG" --format 'Entrypoint={{.Config.Entrypoint}} Cmd={{.Config.Cmd}} Env={{range .Config.Env}}{{.}} {{end}}' 2>&1 | head -c 800; echo
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
