#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。全部停掉（base + opt + 孤儿 worker），本次不启动任何东西。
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
  echo "### 写入：全部停止 vLLM/TP2 进程（不动其他用户任务）"
  echo

  cp -f "$TP2/nuke_all_tp2.sh" "$P/nuke_all_tp2.sh"
  chmod +x "$P/nuke_all_tp2.sh"
  bash -n "$P/nuke_all_tp2.sh" && echo "syntax OK"

  echo
  echo "===== 执行（容器内） ====="
  docker exec "$CT" bash -lc "bash $P/nuke_all_tp2.sh" 2>&1
  echo
  echo "### 完成：已全部停止"
} 2>&1 | tee "$OUT"
