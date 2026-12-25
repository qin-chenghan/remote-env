#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。上一轮 stop_and_start 只 kill 不 -9，旧 api_server(127917) 未退出占 8848；
#       这里用 /proc 扫描 + kill -9 强制清理 qwen3-8b-w8a8 的 vLLM/TP2 进程与链，再重启并行链。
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
  echo "### 写入：kill -9 强制停旧 TP2 进程 + 重启 base/opt 并行链"
  echo

  echo "===== 部署 force_stop_and_start 脚本 ====="
  cp -f "$TP2/force_stop_and_start.sh" "$P/force_stop_and_start.sh"
  chmod +x "$P/force_stop_and_start.sh"
  bash -n "$P/force_stop_and_start.sh" && echo "syntax OK"

  echo
  echo "===== 执行（容器内） ====="
  docker exec "$CT" bash -lc "bash $P/force_stop_and_start.sh" 2>&1
  echo
  echo "### 完成：强制停 + 启动并行链"
} 2>&1 | tee "$OUT"
