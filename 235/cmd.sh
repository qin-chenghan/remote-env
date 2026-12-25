#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。上一轮并行链因旧串行 base 仍占 8848 导致 base 启动失败、opt 在 8849 跑；
#       这里用容器内脚本精确停旧 TP2 进程（不自杀），清半成品目录，重新启动 base/opt 并行链。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
TP2="$DIR/payload/tp2"
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停旧 TP2 进程 → 重启 base/opt 并行链"
  echo

  echo "===== 部署 stop_and_start 脚本 ====="
  cp -f "$TP2/stop_and_start_parallel.sh" "$P/stop_and_start_parallel.sh"
  chmod +x "$P/stop_and_start_parallel.sh"
  bash -n "$P/stop_and_start_parallel.sh" && echo "syntax OK"
  cp -f "$TP2/chain_235_tp2_parallel.sh" "$P/chain_235_tp2_parallel.sh" 2>/dev/null || true

  echo
  echo "===== 执行（容器内） ====="
  docker exec "$CT" bash -lc "bash $P/stop_and_start_parallel.sh" 2>&1
  echo
  echo "### 完成：停旧 + 启动并行链"
} 2>&1 | tee "$OUT"
