#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 本轮只读：诊断 docker daemon 未运行的原因 + GPU 显存占用者。"

  echo
  echo "== 1. docker 服务状态 =="
  systemctl status docker --no-pager 2>&1 | head -20
  echo "-- is-active --"
  systemctl is-active docker 2>&1
  systemctl is-enabled docker 2>&1

  echo
  echo "== 2. docker 最近日志 =="
  journalctl -u docker -n 40 --no-pager 2>&1 | tail -40

  echo
  echo "== 3. 磁盘（docker 起不来最常见原因）=="
  df -h / /var /var/lib/docker /home 2>&1 | head -8
  echo "-- inode --"
  df -i / 2>&1 | head -3

  echo
  echo "== 4. docker socket 与数据目录 =="
  ls -l /var/run/docker.sock /run/docker.sock 2>&1
  ls -d /var/lib/docker 2>&1
  du -sh /var/lib/docker 2>/dev/null

  echo
  echo "== 5. docker 进程 =="
  pgrep -af 'dockerd|containerd' 2>/dev/null | head -5 || echo "无 dockerd/containerd 进程"

  echo
  echo "== 6. GPU 显存占用者 =="
  echo "-- ixsmi --"
  /usr/local/corex/bin/ixsmi 2>/dev/null | grep -E 'MiB /|%' | head -12
  echo "-- 相关进程 --"
  ps -ef 2>/dev/null | grep -iE 'vllm|python.*api_server|corex' | grep -v grep | head -10 || true

  echo
  echo "== 7. 是否有其他容器运行时 =="
  pgrep -af 'podman|nerdctl' 2>/dev/null | head -3 || echo "无"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
