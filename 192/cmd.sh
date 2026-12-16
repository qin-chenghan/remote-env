#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(profile.d) + 容器验证**。配 ixsmi 全局可用；用镜像原生 python3(3.12) 验 torch/vllm 认卡。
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
  echo "### 写入：profile.d + 容器验证(py3.12)"

  echo
  echo "===== 1. 配 /etc/profile.d/corex.sh（ixsmi 全局可用）====="
  cat > /etc/profile.d/corex.sh <<'EOF'
export PATH=/usr/local/corex/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:$LD_LIBRARY_PATH
EOF
chmod 644 /etc/profile.d/corex.sh
cat /etc/profile.d/corex.sh
echo "-- 验证（新 shell 加载后）--"
bash -lc 'command -v ixsmi && ixsmi 2>&1 | grep -E "BI-V|MiB" | head -4'

  echo
  echo "===== 2. 容器内验证：python3(3.12) + torch + vllm ====="
  docker run --rm \
      --device=/dev/iluvatar0 --device=/dev/iluvatar1 --device=/dev/iluvatar2 --device=/dev/iluvatar3 \
      -v /dev:/dev -v /home:/home -v /lib/modules:/lib/modules:ro \
      -v /usr/local/corex-5.0.0/lib64:/opt/corex-host:ro \
      -e LD_LIBRARY_PATH=/opt/corex-host:/usr/local/corex/lib64:/usr/local/openmpi/lib:/usr/local/lib \
      --entrypoint /bin/bash "$TAG" -lc '
        echo "PY: $(which python3) / $(python3 -V 2>&1)";
        echo "--- torch ---";
        python3 -c "import torch; print(\"torch \"+torch.__version__); print(\"device_count=\"+str(torch.cuda.device_count())); print(torch.cuda.get_device_name(0) if torch.cuda.is_available() else \"cuda NOT available\")" 2>&1 | head -10;
        echo "--- vllm ---";
        python3 -c "import vllm; print(\"vllm \"+vllm.__version__)" 2>&1 | head -8;
      ' 2>&1 | head -40

  echo
  echo "===== 3. 镜像内 python / 包探测（容器内直接看）====="
  docker run --rm --entrypoint /bin/bash "$TAG" -lc '
    python3 -V 2>&1;
    ls /opt/ 2>/dev/null;
    python3 -m pip list 2>/dev/null | grep -iE "^torch |^vllm |^triton |^transformers " | head
  ' 2>&1 | head -25
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
