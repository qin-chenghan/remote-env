#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(load 镜像)**。先确认 ixsmi 认卡，再后台 docker load 23G 镜像。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TAR=/home/qch/env/corex5-py311-x86.tar
L=/tmp/docker_load.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：确认 ixsmi + 后台 docker load"

  echo
  echo "===== 1. ixsmi 认卡（用绝对路径）====="
  /usr/local/corex/bin/ixsmi 2>&1 | grep -E 'BI-V|MiB|Error|could not|Iluvatar' | head -15

  echo
  echo "===== 2. 镜像 tar / 空间 ====="
  ls -lh "$TAR" 2>&1
  df -h /home | tail -1
  echo "-- 当前 docker 镜像数 --"; docker images 2>/dev/null | wc -l

  echo
  echo "===== 3. 后台 docker load（日志 $L）====="
  if [ ! -f "$TAR" ]; then echo "ERROR: tar 不存在"; exit 3; fi
  : > "$L"
  setsid nohup bash -c "date '+[load start] %F %T' >> $L; docker load -i $TAR >> $L 2>&1; echo \"[load done] rc=\$? \$(date '+%F %T')\" >> $L" >/dev/null 2>&1 &
  sleep 5
  echo "-- load 进程 --"; pgrep -af 'docker load' | head
  echo "-- 日志头 --"; cat "$L"

  echo
  echo "===== 4. 查询方式 ====="
  echo "进度: tail -f $L ; docker images | grep -i corex"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
