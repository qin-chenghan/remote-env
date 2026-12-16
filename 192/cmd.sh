#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 192 容器内网络（apt/pip 连通性）+ 是否已收到 bundle。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：容器内网络 + bundle 到位"

  echo
  echo "===== 1. bundle 是否已到 /home/qch/env ====="
  ls -ld /home/qch/env/corex5-py311-x86_64-20261105 2>/dev/null || echo "bundle 未到"

  echo
  echo "===== 2. 203->192 scp 通道（192 能否被 203 访问到 root）====="
  echo "（这是从 203 发起的前提，192 侧只看 sshd 开没开）"
  ss -ltnp 2>/dev/null | grep ':22' | head -2

  echo
  echo "===== 3. 容器内 pip 源 / 网络 ====="
  docker exec corex5-py311 bash -lc '
    echo "-- pip 配置 --"; cat /etc/pip.conf ~/.pip/pip.conf ~/.config/pip/pip.conf 2>/dev/null | head -20
    echo "-- PIP_INDEX_URL --"; echo "${PIP_INDEX_URL:-未设}"
    echo "-- 试连 pypi --"; timeout 8 python3 -c "import urllib.request; print(urllib.request.urlopen(\"https://pypi.org/simple/\", timeout=6).status)" 2>&1 | head -3
    echo "-- 试连华为镜像 --"; timeout 8 python3 -c "import urllib.request; print(urllib.request.urlopen(\"https://mirrors.huaweicloud.com/python/\", timeout=6).status)" 2>&1 | head -3
  ' 2>&1 | head -30

  echo
  echo "===== 4. set_proxy.sh 内容 ====="
  cat /home/qch/env/set_proxy.sh 2>/dev/null | head -30

  echo
  echo "===== 5. 容器内 pip / apt 是否可用 ====="
  docker exec corex5-py311 bash -lc 'python3 -m pip --version 2>&1 | head -2; apt-get --version 2>&1 | head -1; gcc --version 2>&1 | head -1; g++ --version 2>&1 | head -1; getconf GNU_LIBC_VERSION 2>&1' 2>&1 | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
