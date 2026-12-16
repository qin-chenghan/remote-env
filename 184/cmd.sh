#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 184 上找原版 litehost_perf.zip 包的位置。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：找 litehost_perf.zip"

  echo
  echo "===== 1. 按名字找 ====="
  find /home /root /opt /tmp -maxdepth 5 -iname 'litehost_perf*.zip' 2>/dev/null | head -20

  echo
  echo "===== 2. 找 litehost 相关目录 ====="
  find /home /opt -maxdepth 5 -type d -iname 'litehost*' 2>/dev/null | head -20

  echo
  echo "===== 3. 找 vllmBench_lite.sh 原件 ====="
  find /home /opt -maxdepth 6 -name 'vllmBench_lite*.sh' 2>/dev/null | head -20

  echo
  echo "===== 4. 找 litehost_perf.zip 的其它叫法（litehost*.zip/tarz）====="
  find /home /opt -maxdepth 5 -iname 'litehost*' \( -name '*.zip' -o -name '*.tar*' -o -name '*.tgz' \) 2>/dev/null | xargs -r ls -lh 2>/dev/null | head -20

  echo
  echo "===== 5. 当前 184 上跑的容器挂载里有没有 litehost ====="
  docker ps -a --format '{{.Names}}' 2>/dev/null | head -10
  for c in $(docker ps --format '{{.Names}}' 2>/dev/null | head -5); do
    echo "-- $c binds --"; docker inspect "$c" --format '{{range .HostConfig.Binds}}{{.}} {{end}}' 2>/dev/null | tr ' ' '\n' | grep -i litehost | head -3
  done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
