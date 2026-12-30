#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。查驱动下载/安装是否卡住：curl 进程、部分文件大小、日志增长、磁盘。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DRV="/root/transfer/NVIDIA-Linux-aarch64-595.84.run"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：检查下载/安装进程状态"
  echo

  echo "===== 1. 进程 ====="
  ps -eo pid,etime,stat,args 2>/dev/null | grep -E 'cmd\.sh|curl|NVIDIA-Linux|nvidia-installer|nvidia-smi' | grep -v grep | head -20 || echo "(无相关进程)"

  echo
  echo "===== 2. 目标文件状态 ====="
  ls -la "$DRV" 2>&1
  echo "-- 5 秒内是否增长 --"
  if [[ -f "$DRV" ]]; then
    s1=$(stat -c %s "$DRV" 2>/dev/null || echo 0); sleep 5
    s2=$(stat -c %s "$DRV" 2>/dev/null || echo 0)
    echo "size: $s1 -> $s2  (delta=$((s2 - s1)) bytes)"
    echo "target=317751308 bytes"
  else
    echo "(文件不存在)"
  fi

  echo
  echo "===== 3. 最近日志文件 5 秒内是否增长 ====="
  L=$(ls -t "$DIR/tmp"/*.log 2>/dev/null | head -1)
  echo "latest=$L"
  if [[ -n "$L" ]]; then
    a=$(stat -c %s "$L"); sleep 5; b=$(stat -c %s "$L")
    echo "log size: $a -> $b (delta=$((b - a)))"
    echo "-- 日志尾部 --"
    tail -15 "$L"
  fi

  echo
  echo "===== 4. 磁盘与网络 ====="
  df -h / /root 2>/dev/null | tail -3
  echo "-- 到代理的连通性 --"
  timeout 5 bash -c '</dev/tcp/90.255.89.132/3129' 2>&1 && echo "proxy 90.255.89.132:3129 OK" || echo "proxy 不通"

  echo
  echo "### 完成：状态检查"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
