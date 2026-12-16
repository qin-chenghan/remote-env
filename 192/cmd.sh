#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。192 装天数卡的准备现状：OS/docker/磁盘/驱动/现有镜像。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER  user=$(whoami) arch=$(uname -m) host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 装卡前置现状"

  echo
  echo "===== 1. OS / 内核 ====="
  grep -E "^PRETTY_NAME|^VERSION=" /etc/os-release 2>/dev/null | head -2
  uname -r

  echo
  echo "===== 2. docker ====="
  docker --version 2>&1
  (docker info --format 'RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Driver: {{.Driver}}' 2>&1 || sudo docker info --format 'RootDir: {{.DockerRootDir}} | Images: {{.Images}}' 2>&1) | head -2

  echo
  echo "===== 3. 现有镜像（grep corex）====="
  (docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' 2>/dev/null || sudo docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' 2>/dev/null) | grep -iE 'corex|REPOSITORY' | head -15

  echo
  echo "===== 4. 磁盘 ====="
  df -h / /home /data 2>/dev/null | grep -vE '^tmpfs|^devtmpfs'
  D=$(docker info --format '{{.DockerRootDir}}' 2>/dev/null); echo "DockerRootDir=$D"; df -h "$D" 2>/dev/null | tail -1

  echo
  echo "===== 5. GPU 设备 / 驱动 ====="
  lspci 2>/dev/null | grep -iE 'iluvatar|1e3e|display|3d|processing' | head -8
  ls -l /dev/iluvatar* 2>/dev/null | head -8 || echo "无 /dev/iluvatar*"
  (which ixsmi && ixsmi 2>&1 | grep -E 'BI-V|MiB' | head -8) 2>&1 || echo "ixsmi 不可用"
  echo "-- 已装 corex 用户态 --"
  ls -d /usr/local/corex* 2>/dev/null
  echo "-- 驱动 .run 包位置 --"
  ls -lh /home/*/transfer/corex-driver*.run /root/*.run 2>/dev/null | head

  echo
  echo "===== 6. /etc/docker/daemon.json ====="
  cat /etc/docker/daemon.json 2>/dev/null | head -40
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
