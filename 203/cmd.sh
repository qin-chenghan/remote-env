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
  echo "### 本轮【写入】："
  echo "###   1) 恢复 docker socket"
  echo "###   2) vacuum journal 到 200M"
  echo "###   3) 删除旧 /var/log/messages-*（保留最近 3 份）"
  echo "### 不改 /data 下任何东西。"

  echo
  echo "===== 执行前状态 ====="
  df -h / | tail -1
  echo "-- journal --"
  journalctl --disk-usage 2>&1
  echo "-- messages 轮转文件 --"
  ls -lsh /var/log/messages* 2>/dev/null | head -15
  echo "-- /data/log 归属（只读确认，不动）--"
  ls -ld /data/log /data/log/CubeMaster 2>/dev/null
  ls -l /data/log/CubeMaster/cubemaster-req.log 2>/dev/null

  echo
  echo "===== 步骤 1：恢复 docker socket ====="
  systemctl restart docker.socket 2>&1
  sleep 2
  ls -l /run/docker.sock 2>&1
  echo "-- docker 可用性 --"
  docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}' 2>&1 | head -10

  echo
  echo "===== 步骤 2：vacuum journal 到 200M ====="
  journalctl --vacuum-size=200M 2>&1 | tail -5
  journalctl --disk-usage 2>&1

  echo
  echo "===== 步骤 3：清理旧 messages 日志 ====="
  echo "-- 删除前保留清单（按时间，保留最近 3 份）--"
  mapfile -t MSGS < <(ls -1t /var/log/messages-* 2>/dev/null)
  echo "共 ${#MSGS[@]} 份轮转文件"
  for i in "${!MSGS[@]}"; do
    if (( i < 3 )); then echo "  保留: ${MSGS[$i]}"; else echo "  删除: ${MSGS[$i]}"; rm -f "${MSGS[$i]}" && echo "    -> 已删"; fi
  done

  echo
  echo "===== 执行后状态 ====="
  df -h / | tail -1
  journalctl --disk-usage 2>&1
  echo "-- 可用空间 --"
  df -h / | awk 'NR==2{print "avail="$4}'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
