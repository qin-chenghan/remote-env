#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。从 203 探测到 192 的连通性、192 的 docker/磁盘/驱动现状。不改 192。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H192=141.61.11.192

{
  echo "### server: $SERVER (203)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：探测 203→192 与 192 现状"

  echo
  echo "===== 1. 本地待传文件 ====="
  ls -lh /data-hdd/corex5-py311-x86.tar 2>&1

  echo
  echo "===== 2. 到 192 的连通性（ping / 22 端口）====="
  ping -c 2 -W 2 "$H192" 2>&1 | tail -3
  echo "-- nc 22 --"
  (timeout 5 bash -c "cat < /dev/null > /dev/tcp/$H192/22" && echo "22 端口通") 2>&1 || echo "22 端口不通"

  echo
  echo "===== 3. 203→192 ssh 免密? （BatchMode 试连）====="
  for U in root qch; do
    echo "-- 试 $U@$H192 --"
    ssh -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=no "$U@$H192" 'echo "ssh OK as $(whoami)@$(hostname); uname -m"' 2>&1 | head -3
  done

  echo
  echo "===== 4. 若免密可行，读 192 现状（docker/磁盘/驱动）====="
  REMOTE_CMD='echo "--- whoami/host ---"; whoami; hostname; uname -m;
    echo "--- docker ---"; (docker info --format "RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Driver: {{.Driver}}" 2>&1 || sudo docker info --format "RootDir: {{.DockerRootDir}} | Images: {{.Images}}" 2>&1) | head -2;
    docker --version 2>&1;
    echo "--- 镜像里是否已有 corex ---"; (docker images --format "{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}" 2>/dev/null || sudo docker images --format "{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}" 2>/dev/null) | grep -iE "corex|REPOSITORY" | head;
    echo "--- 磁盘 ---"; df -h / /home /data /var/lib/docker 2>/dev/null | grep -vE "^tmpfs|^devtmpfs";
    echo "--- GPU 驱动 ---"; ls /dev/iluvatar* 2>/dev/null | head; (which ixsmi && ixsmi 2>&1 | grep -E "BI-V|MiB" | head -6) 2>&1 || echo "ixsmi 不可用";
    echo "--- 系统 ---"; cat /etc/os-release 2>/dev/null | grep -E "^PRETTY_NAME|^VERSION=" | head -2'
  for U in root qch; do
    echo "===== 192 现状（$U）====="
    ssh -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=no "$U@$H192" "$REMOTE_CMD" 2>&1 | head -60
  done

  echo
  echo "===== 5. 203 已有 ssh 私钥 / known_hosts ====="
  ls -l ~/.ssh/ 2>/dev/null | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
