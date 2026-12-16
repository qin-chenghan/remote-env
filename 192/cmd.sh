#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读(容器内诊断)**。查 cuda NOT available (Error 1001) 原因：容器内 /dev、libcuda、权限。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
TAG=corex5-py311:source-x86-20261105

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：Error 1001 诊断"

  echo
  echo "===== 1. 用 --privileged 起容器，看 /dev 与 libcuda ====="
  docker run --rm --privileged \
      -v /dev:/dev -v /home:/home -v /lib/modules:/lib/modules:ro \
      -v /usr/local/corex-5.0.0/lib64:/opt/corex-host:ro \
      -e LD_LIBRARY_PATH=/opt/corex-host:/usr/local/corex/lib64:/usr/local/openmpi/lib:/usr/local/lib \
      --entrypoint /bin/bash "$TAG" -lc '
        echo "--- /dev/iluvatar* ---"; ls -l /dev/iluvatar* 2>&1 | head
        echo "--- /opt/corex-host ---"; ls -l /opt/corex-host/ 2>&1 | head
        echo "--- ldd libcuda ---"; ldd /opt/corex-host/libcuda.so.1 2>&1 | head -8
        echo "--- ixsmi in container ---"; (ixsmi 2>&1 || /usr/local/corex/bin/ixsmi 2>&1) | grep -E "BI-V|MiB|Error|could not" | head -6
        echo "--- torch init (privileged) ---"
        python3 -c "import torch; print(\"count=\"+str(torch.cuda.device_count())); print(\"avail=\"+str(torch.cuda.is_available())); torch.cuda.init(); print(\"init_ok\"); print(torch.cuda.get_device_name(0))" 2>&1 | head -15
      ' 2>&1 | head -60

  echo
  echo "===== 2. 对比：203 那容器启动参数（本机有没有类似可参考的容器）====="
  docker ps -a --format '{{.Names}} | {{.Image}} | {{.Status}}' 2>/dev/null | head -15
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
