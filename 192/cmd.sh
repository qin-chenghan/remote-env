#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。192 停机后检查：机器状态、opt 9case 采到哪、有没有数据、有没有报错。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
R=$D/vllmBench/1217-opt_20261217_121022

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 停机后 opt 采集状态"

  echo
  echo "===== 1. 机器/uptime/重启 ====="
  uptime 2>/dev/null
  who -b 2>/dev/null | head -2
  echo "-- 最近启动 --"; last reboot 2>/dev/null | head -3

  echo
  echo "===== 2. 容器与进程 ====="
  docker ps --format '{{.Names}} {{.Status}}' 2>&1 | head -5
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_opt|api_server' | head -4 || echo 无 vllm 进程" 2>&1 | head -6

  echo
  echo "===== 3. opt 采集日志尾部（/home/qch/scripts/litehost_perf/opt_run.log）====="
  ls -l "$D/opt_run.log" 2>/dev/null
  tail -30 "$D/opt_run.log" 2>/dev/null

  echo
  echo "===== 4. 结果目录进度 ====="
  ls -d "$R" 2>/dev/null || ls -d $D/vllmBench/1217-opt_* 2>/dev/null
  ls "$R" 2>/dev/null | head -20
  echo "-- json 数 --"; ls "$R"/bs8_*.json 2>/dev/null | wc -l
  echo "-- 各 case 状态 --"
  for c in "$R"/bs8_*/; do echo "  $(basename $c) $(ls $c 2>/dev/null | tr '\n' ' ')"; done 2>/dev/null | head -12
  echo "-- logs --"; ls "$R/logs" 2>/dev/null | head -6

  echo
  echo "===== 5. 错误检查 ====="
  grep -nE 'ERROR|FATAL|Traceback|Killed|OOM' "$D/opt_run.log" 2>/dev/null | tail -10
  echo "-- dmesg 末尾（OOM/killed?）--"
  dmesg 2>/dev/null | tail -20

  echo
  echo "===== 6. 磁盘 ====="
  df -h / /home 2>/dev/null | grep -vE '^tmpfs|^devtmpfs'
  docker exec "$CT" bash -lc 'df -h / /tmp /pgo 2>/dev/null | tail -4' 2>&1 | head -6
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
