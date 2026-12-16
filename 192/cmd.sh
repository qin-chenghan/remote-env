#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。load 进度 + 用正确 LD_LIBRARY_PATH 跑 ixsmi。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
L=/tmp/docker_load.log
LIB=/usr/local/corex-5.0.0/lib64

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：load 进度 + ixsmi(带lib) "

  echo
  echo "===== 1. load 进度 ====="
  pgrep -af 'docker load' | head
  echo "-- 日志尾 --"; tail -8 "$L" 2>/dev/null

  echo
  echo "===== 2. 目标镜像是否已进 docker ====="
  docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' 2>/dev/null | grep -iE 'corex|438486a0' | head
  echo "-- 全部 <none> --"
  docker images --format '{{.ID}} {{.Size}} {{.CreatedSince}}' --filter 'dangling=true' 2>/dev/null | head

  echo
  echo "===== 3. ixsmi（带 $LIB）====="
  ls -l "$LIB/libixml.so" "$LIB/libcuda.so.1" 2>/dev/null
  LD_LIBRARY_PATH="$LIB:${LD_LIBRARY_PATH:-}" "$LIB/../bin/ixsmi" 2>&1 | head -40

  echo
  echo "===== 4. 设备/模块 ====="
  ls -l /dev/iluvatar* 2>/dev/null
  lsmod | grep iluvatar
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
