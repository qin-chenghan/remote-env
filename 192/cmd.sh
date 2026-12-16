#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。用干净 env 验证 py3.11 venv（unset PYTHONPATH/PYTHONHOME 等）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：干净 env 验证 py3.11 venv"

  echo
  echo "===== 1. 容器 env 里的 PYTHONPATH ====="
  docker exec "$CT" bash -lc 'echo "PYTHONPATH=${PYTHONPATH:-未设}"; echo "PYTHONHOME=${PYTHONHOME:-未设}"'

  echo
  echo "===== 2. 干净 env 验证（unset PYTHONPATH/PYTHONHOME/PYTHONNOUSERSITE 等）====="
  docker exec "$CT" bash -lc '
    env -u PYTHONPATH -u PYTHONHOME -u PYTHONNOUSERSITE \
      /opt/corex311/bin/python -c "
import sys
print(\"py:\", sys.version.split()[0], \"| exe:\", sys.executable)
import torch
print(\"torch\", torch.__version__, \"count=\", torch.cuda.device_count(), \"avail=\", torch.cuda.is_available())
import vllm
print(\"vllm\", vllm.__version__)
import ixformer
print(\"ixformer ok\")
import triton
print(\"triton\", triton.__version__)
" 2>&1 | head -20
  '

  echo
  echo "===== 3. activation（configure_activation.py 写进了哪）====="
  docker exec "$CT" bash -lc '
    grep -nE "COREX311|corex311|PYTHONPATH|PATH=" /root/.bashrc /etc/profile.d/*.sh /etc/bash.bashrc 2>/dev/null | head -15
    echo "-- activate 内容头部 --"; head -20 /opt/corex311/bin/activate 2>/dev/null
  '

  echo
  echo "===== 4. commit 后的镜像 ====="
  docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' | grep -E 'py3116-env|source-x86'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
