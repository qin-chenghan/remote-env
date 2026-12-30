#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。18132 第二轮：摸清外网/DNS/代理、dnf 源、是否已有 NVIDIA 驱动包
#   （本机或可传输位置）、Secure Boot 状态、可用 transfer 目录。为装 aarch64 驱动做准备。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：网络/代理/驱动包来源摸底"
  echo

  echo "===== 1. 网络配置 ====="
  ip -br addr 2>/dev/null | head -10
  echo "-- 路由 --"
  ip route 2>/dev/null | head -10
  echo "-- DNS --"
  cat /etc/resolv.conf 2>/dev/null | grep -v '^#' | head -10
  echo "-- 默认网关连通性 --"
  GW=$(ip route 2>/dev/null | awk '/^default/{print $3; exit}')
  echo "GW=$GW"
  [[ -n "$GW" ]] && { ping -c 1 -W 2 "$GW" 2>&1 | tail -2; } || true
  echo "-- 代理环境变量 --"
  env | grep -iE 'proxy|no_proxy' || echo "(无 proxy 环境变量)"
  for f in /etc/environment /etc/profile.d/*proxy* /etc/profile.d/*Proxy*; do
    [[ -f "$f" ]] && { echo "-- $f"; grep -iE 'proxy' "$f" | head -5; }
  done 2>/dev/null
  echo "-- 直接 IP 连通性（绕过 DNS）--"
  for ip in 223.5.5.5 8.8.8.8 10.0.0.1; do
    timeout 3 bash -c "</dev/tcp/$ip/443" 2>/dev/null && echo "$ip:443 OK" || echo "$ip:443 不通"
  done
  echo "-- 内网常见镜像/跳板机可达性 --"
  for h in mirrors.aliyun.com mirrors.huaweicloud.com repo.huaweicloud.com; do
    timeout 5 getent hosts "$h" >/dev/null 2>&1 && echo "DNS $h OK" || echo "DNS $h 失败"
  done
  echo

  echo "===== 2. dnf 源与包可用性（只读）====="
  ls /etc/yum.repos.d/ 2>/dev/null | head -10
  timeout 20 dnf repolist 2>&1 | tail -15
  echo "-- nvidia 相关可安装包 --"
  timeout 20 dnf list available 2>/dev/null | grep -iE 'nvidia|dkms' | head -15 || echo "(无或 dnf 不可用)"
  echo

  echo "===== 3. Secure Boot / EFI ====="
  command -v mokutil >/dev/null && mokutil --sb-state 2>&1 | head -5 || echo "(无 mokutil)"
  ls /sys/firmware/efi/ 2>/dev/null | head -3
  echo

  echo "===== 4. 本机已有的 NVIDIA 驱动包 / 安装器 ====="
  find / -xdev -maxdepth 4 \( -iname '*NVIDIA*' -o -iname '*.run' \) 2>/dev/null | grep -viE '/proc|/sys' | head -40
  echo "-- 常见落包目录 --"
  ls -la /root /root/Downloads /root/transfer /home /opt /usr/local 2>/dev/null | head -40
  echo "-- 其他用户的 home --"
  ls -la /home/ 2>/dev/null | head -20
  echo "-- 磁盘上的大文件(.run/.tar/.zip>100M) --"
  find / -xdev -size +100M \( -name '*.run' -o -name '*.tar*' -o -name '*.zip' -o -name '*.iso' \) 2>/dev/null | head -20
  echo

  echo "===== 5. 到其他已知机器的连通性（只读，1 次快速探测）====="
  for target in 192.168.25.84 47.114.79.32 10.0.0.1; do
    timeout 2 bash -c "</dev/tcp/$target/22" 2>/dev/null && echo "$target:22 OK" || echo "$target:22 不通"
  done
  echo "-- ssh 客户端 --"
  command -v ssh && command -v scp && ls -la ~/.ssh 2>/dev/null | head -5
  echo

  echo "===== 6. 容器现状 / 镜像 ====="
  timeout 15 docker images 2>&1 | head -15 || echo "(docker 不可用)"
  echo "-- 运行中容器 --"
  timeout 15 docker ps 2>&1 | head -10
echo

  echo "### 完成：18132 网络与驱动包来源摸底"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
