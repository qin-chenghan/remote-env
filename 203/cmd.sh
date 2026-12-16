#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读现状**（不装包、不建密钥）。确认 203 上 sshpass/expect 可用性 + 读 192 现状。
# 密码经环境变量 SSHPASS 传入，每次用完即散，不写 ~/.ssh、不装 authorized_keys。
# 运行：SSHPASS='xxxx' bash 203/cmd.sh
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H192=141.61.11.192
: "${SSHPASS:?需先提供 192 root 密码：SSHPASS=xxx bash 203/cmd.sh}"
export SSHPASS

REMOTE='echo "whoami=$(whoami) host=$(hostname) arch=$(uname -m)";
  echo "--- OS ---"; grep -E "^PRETTY_NAME|^VERSION=" /etc/os-release 2>/dev/null | head -2;
  echo "--- docker ---"; docker --version 2>&1; docker info --format "RootDir: {{.DockerRootDir}} | Images: {{.Images}} | Driver: {{.Driver}}" 2>&1 | head -2;
  echo "--- 现有 corex 镜像 ---"; docker images --format "{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}" 2>&1 | grep -iE "corex|REPOSITORY" | head -10;
  echo "--- 磁盘 ---"; df -h / /home /data 2>/dev/null | grep -vE "^tmpfs|^devtmpfs";
  echo "--- DockerRootDir 空间 ---"; D=$(docker info --format "{{.DockerRootDir}}" 2>/dev/null); echo "root=$D"; df -h "$D" 2>/dev/null | tail -1;
  echo "--- GPU 驱动 ---"; ls /dev/iluvatar* 2>/dev/null | head -6; (which ixsmi >/dev/null 2>&1 && ixsmi 2>&1 | grep -E "BI-V|MiB" | head -8) || echo "ixsmi 不可用"'

{
  echo "### server: $SERVER (203) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：探 sshpass/expect + 读 192 现状"

  echo
  echo "===== 1. 工具 ====="
  echo "sshpass: $(command -v sshpass || echo 无)"
  echo "expect : $(command -v expect  || echo 无)"
  echo "dnf 可装? : $(dnf info sshpass >/dev/null 2>&1 && echo yes || echo no)"

  echo
  echo "===== 2. 连通性 ====="
  ping -c 2 -W 2 "$H192" 2>&1 | tail -2
  (timeout 5 bash -c "cat < /dev/null > /dev/tcp/$H192/22" && echo "22通") 2>&1 || echo "22不通"

  echo
  echo "===== 3. 读 192 现状（优先 sshpass，其次 expect）====="
  if command -v sshpass >/dev/null 2>&1; then
    sshpass -e ssh -o StrictHostKeyChecking=no -o ConnectTimeout=8 root@$H192 "$REMOTE" 2>&1 | head -60
  elif command -v expect >/dev/null 2>&1; then
    expect -c "
      set timeout 20
      spawn ssh -o StrictHostKeyChecking=no root@$H192 {$(echo "$REMOTE" | tr '\n' ';')}
      expect { -re yes/no {send \"yes\r\"; exp_continue} -re assword {send \"\$env(SSHPASS)\r\"; exp_continue} eof }
    " 2>&1 | sed 's/\r//g' | head -60
  else
    echo "203 无 sshpass 也无 expect，需先装其一（dnf install -y sshpass）"
  fi
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
