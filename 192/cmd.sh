#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(docker commit)**。验证 py3.11 venv 能用 → commit 成持久镜像。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
NEWIMG=corex5-py311:py3116-env-x86-20261105

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：验证 venv + docker commit 持久化"

  echo
  echo "===== 1. 验证 py3.11 venv ====="
  docker exec "$CT" bash -lc '
    source /opt/corex311/bin/activate
    echo "python: $(python -V 2>&1)"
    python -c "import torch; print(\"torch \"+torch.__version__); print(\"device_count=\"+str(torch.cuda.device_count())); print(\"avail=\"+str(torch.cuda.is_available()))" 2>&1 | head -6
    python -c "import vllm; print(\"vllm \"+vllm.__version__)" 2>&1 | head -3
    python -c "import ixformer; print(\"ixformer ok\")" 2>&1 | head -3
  ' 2>&1 | head -20

  echo
  echo "===== 2. docker commit 成持久镜像（含 /opt/corex311）====="
  docker commit "$CT" "$NEWIMG" 2>&1 | tail -2
  echo "-- 新镜像 --"
  docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' | grep py3116-env

  echo
  echo "===== 3. 说明后续如何用（重建容器时用新镜像）====="
  echo "容器当前还是运行中的 corex5-py311（基于 source-x86 镜像 + commit 内容现在也在新镜像里）"
  echo "以后重建容器用 $NEWIMG 即可带 /opt/corex311"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
