#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 docker load 进度 + ixsmi 完整输出（确认认卡）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
L=/tmp/docker_load.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：load 进度 + ixsmi"

  echo
  echo "===== 1. load 进程/日志 ====="
  pgrep -af 'docker load' | head
  echo "-- 日志尾 --"; tail -8 "$L" 2>/dev/null

  echo
  echo "===== 2. docker 镜像（看 corex / 无名镜像）====="
  docker images --format '{{.Repository}}:{{.Tag}} | {{.ID}} | {{.Size}}' 2>/dev/null | head -20
  echo "-- <none> 计数 --"; docker images --format '{{.Repository}}' 2>/dev/null | grep -c '^<none>$'

  echo
  echo "===== 3. ixsmi 完整输出（不 grep）====="
  echo '--- 直接调 ---'
  /usr/local/corex/bin/ixsmi 2>&1 | head -40
  echo '--- 带 LD_LIBRARY_PATH ---'
  LD_LIBRARY_PATH=/usr/local/corex/lib64:$LD_LIBRARY_PATH /usr/local/corex/bin/ixsmi 2>&1 | head -40

  echo
  echo "===== 4. dmesg 里 iluvatar 识别信息 ====="
  dmesg 2>/dev/null | grep -iE 'iluvatar|corex' | tail -10
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
