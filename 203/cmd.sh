#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 203 旧 dockerd（/home/docker）与 corex5-py311 容器现状。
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
  echo "### 只读：203 旧 dockerd / corex5-py311 现状"
  echo

  echo "===== 1. dockerd 进程与 socket ====="
  ps -eo pid,cmd | grep -E "dockerd" | grep -v grep | head -5
  ls -la /var/run/docker*.sock /run/docker*.sock 2>/dev/null
  cat /etc/docker/daemon.json 2>/dev/null | head -20

  echo
  echo "===== 2. 当前 docker daemon ====="
  docker info 2>/dev/null | grep -E "Docker Root Dir|Containers:|Running:" | head -5
  docker ps -a --format '{{.Names}}\t{{.Status}}' 2>/dev/null | head -10

  echo
  echo "===== 3. 旧 dockerd（若在） ====="
  for s in /var/run/docker-old.sock /run/docker-old.sock; do
    if [ -S "$s" ]; then
      echo "-- $s --"
      docker -H "unix://$s" info 2>/dev/null | grep -E "Docker Root Dir|Containers:|Running:" | head -3
      docker -H "unix://$s" ps -a --format '{{.Names}}\t{{.Status}}' 2>/dev/null | head -20
    fi
  done
  echo "-- /home/docker 是否存在 --"
  ls -d /home/docker 2>/dev/null && du -sh /home/docker 2>/dev/null | head -1
  echo "-- 旧 daemon 配置 --"
  ls -la /tmp/docker-old-daemon.json 2>/dev/null && head -20 /tmp/docker-old-daemon.json

  echo
  echo "### 完成：旧 dockerd/容器现状"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
