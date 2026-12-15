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
  echo "### 本轮只读：定位 / 磁盘占用大头 + docker 容器现状，为清理做准备。"

  echo
  echo "== 1. 顶层目录占用（/ 所在文件系统）=="
  du -xhd1 / 2>/dev/null | sort -rh | head -20

  echo
  echo "== 2. docker 数据目录明细 =="
  du -xsh /var/lib/docker/* 2>/dev/null | sort -rh | head -10
  echo "-- docker 系统占用 --"
  docker system df 2>&1 | head -10

  echo
  echo "== 3. 日志占用 =="
  du -xsh /var/log/* 2>/dev/null | sort -rh | head -10
  echo "-- journal 大小 --"
  journalctl --disk-usage 2>&1

  echo
  echo "== 4. 大文件 Top20（/ 分区，>200M）=="
  find / -xdev -type f -size +200M -printf '%s\t%p\n' 2>/dev/null | sort -rn | head -20 | awk '{printf "%.1fG\t%s\n", $1/1073741824, $2}'

  echo
  echo "== 5. 运行中的容器（含端口）=="
  docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}' 2>&1 | head -10

  echo
  echo "== 6. 已停止容器与悬空镜像 =="
  docker ps -a --filter status=exited --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>&1 | head -10
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' 2>&1 | head -15

  echo
  echo "== 7. /home 占用（次大头）=="
  du -xhd1 /home 2>/dev/null | sort -rh | head -10

  echo
  echo "== 8. docker.socket 状态 =="
  systemctl status docker.socket --no-pager 2>&1 | head -12
  ls -l /run/docker.sock /var/run/docker.sock 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
