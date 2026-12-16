#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。用 sshpass(密码经环境变量 SSHPASS 传入，不落盘不入库) 从 203 探测 192 现状。
# 运行方式：SSHPASS='xxxx' bash 203/cmd.sh
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H192=141.61.11.192
: "${SSHPASS:?需先提供 192 root 密码：SSHPASS=xxx bash 203/cmd.sh}"
export SSHPASS
SSHR="sshpass -e ssh -o StrictHostKeyChecking=no -o ConnectTimeout=8 root@$H192"

{
  echo "### server: $SERVER (203)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：sshpass 探测 192 现状（密码经环境变量，不落盘）"

  echo
  echo "===== 1. 本地待传文件 ====="
  ls -lh /data-hdd/corex5-py311-x86.tar 2>&1

  echo
  echo "===== 2. sshpass 是否可用 ====="
  command -v sshpass || { echo "ERROR: 203 无 sshpass，需先安装"; exit 3; }

  echo
  echo "===== 3. 到 192 的 ping / 22 ====="
  ping -c 2 -W 2 "$H192" 2>&1 | tail -3
  (timeout 5 bash -c "cat < /dev/null > /dev/tcp/$H192/22" && echo "22 端口通") 2>&1 || echo "22 端口不通"

  echo
  echo "===== 4. ssh 登录 192 并读现状 ====="
  $SSHR 'echo "whoami=$(whoami) host=$(hostname) arch=$(uname -m)";
    echo "--- OS ---"; grep -E "^PRETTY_NAME|^VERSION=" /etc/os-release 2>/dev/null | head -2;
    echo "--- docker ---"; docker --version 2>&1; docker info --format "RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Driver: {{.Driver}}" 2>&1 | head -2;
    echo "--- 现有 corex 镜像 ---"; docker images --format "{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}" 2>&1 | grep -iE "corex|REPOSITORY" | head -10;
    echo "--- 磁盘 ---"; df -h / /home /data /var/lib/docker 2>/dev/null | grep -vE "^tmpfs|^devtmpfs";
    echo "--- GPU 驱动 ---"; ls /dev/iluvatar* 2>/dev/null | head -6; (which ixsmi >/dev/null 2>&1 && ixsmi 2>&1 | grep -E "BI-V|MiB" | head -8) || echo "ixsmi 不可用";
    echo "--- /etc/docker/daemon.json ---"; cat /etc/docker/daemon.json 2>/dev/null | head -30;
    echo "--- DockerRootDir 可用空间 ---"; D=$(docker info --format "{{.DockerRootDir}}" 2>/dev/null); df -h "$D" 2>/dev/null | tail -1' 2>&1 | head -80
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
