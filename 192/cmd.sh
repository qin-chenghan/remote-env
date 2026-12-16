#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 /home/qch/env 待装文件齐全、镜像 tar 可读、docker 能否 load。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：待装文件与镜像 tar 检查"

  echo
  echo "===== 1. /home/qch/env 文件 ====="
  ls -lh /home/qch/env/ 2>/dev/null
  echo "-- .run / .tar 精确 --"
  ls -lh /home/qch/env/*.run /home/qch/env/*.tar* 2>/dev/null || echo "无 run/tar"

  echo
  echo "===== 2. 镜像 tar 完整性（列 manifest，不 load）====="
  TAR=$(ls /home/qch/env/*.tar 2>/dev/null | head -1)
  echo "TAR=$TAR"
  if [ -n "$TAR" ]; then
    echo "-- tar 顶层结构（前 15）--"
    tar -tf "$TAR" 2>/dev/null | head -15
    echo "-- manifest.json --"
    tar -xOf "$TAR" manifest.json 2>/dev/null | head -c 500; echo
  fi

  echo
  echo "===== 3. 磁盘余量 ====="
  df -h / /home | grep -vE '^tmpfs'

  echo
  echo "===== 4. docker 现状（load 前）====="
  docker --version 2>&1
  docker info --format 'RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Version: {{.ServerVersion}}' 2>&1 | head -1

  echo
  echo "===== 5. 驱动前置复核 ====="
  K=$(uname -r); echo "kernel=$K"
  ls -ld /lib/modules/$K/build 2>&1
  command -v dkms gcc make 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
