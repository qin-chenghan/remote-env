#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 bundle 到 192 + 校验 + 容器内代理可达 + 已挂载点。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
B=/home/qch/env/corex5-py311-x86_64-20261105

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：bundle 校验 + 容器代理可达"

  echo
  echo "===== 1. bundle 到位 ====="
  ls -ld "$B" 2>/dev/null && ls "$B" && du -sh "$B" 2>/dev/null

  echo
  echo "===== 2. SHA256SUMS 校验 ====="
  if [ -f "$B/SHA256SUMS.txt" ]; then
    (cd "$B" && sha256sum --check --ignore-missing SHA256SUMS.txt 2>&1 | tail -20)
  else
    echo "无 SHA256SUMS.txt"
  fi

  echo
  echo "===== 3. 容器内代理可达（apt/pip 要走 set_proxy）====="
  docker exec corex5-py311 bash -lc '
    export http_proxy=http://141.1.20.184:3129 https_proxy=http://141.1.20.184:3129
    echo "-- 代理试连 pypi --"
    timeout 10 python3 -c "import urllib.request; print(urllib.request.urlopen(\"https://pypi.org/simple/\", timeout=8).status)" 2>&1 | head -3
    echo "-- 代理试连 aliyun --"
    timeout 10 python3 -c "import urllib.request; print(urllib.request.urlopen(\"https://mirrors.aliyun.com/pypi/simple/\", timeout=8).status)" 2>&1 | head -3
    echo "-- apt 源配置 --"; ls /etc/apt/sources.list.d/ 2>/dev/null | head; grep -hE "^deb " /etc/apt/sources.list /etc/apt/sources.list.d/* 2>/dev/null | head -3
  ' 2>&1 | head -25

  echo
  echo "===== 4. 容器是否已挂 bundle 到 /mnt/corex311-bundle ====="
  docker inspect corex5-py311 --format '{{range .HostConfig.Binds}}{{.}} {{end}}' 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
