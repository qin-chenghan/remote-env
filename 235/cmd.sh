#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。opt 启动失败根因：GPU2/3 被旧 `kill -9` 留下的孤儿 vLLM worker 占满显存
#       （Free memory 1.69/32 GiB）。清孤儿（不动 base 进程树）后单独重起 opt（GPU 2,3 / 8849）。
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
  echo "### 写入：清 GPU2/3 孤儿 worker → 单独重起 opt（base 继续跑）"
  echo

  echo "===== 部署脚本 ====="
  cp -f "$TP2/clean_orphans_start_opt.sh" "$P/clean_orphans_start_opt.sh"
  chmod +x "$P/clean_orphans_start_opt.sh"
  bash -n "$P/clean_orphans_start_opt.sh" && echo "syntax OK"

  echo
  echo "===== 执行（容器内） ====="
  docker exec "$CT" bash -lc "bash $P/clean_orphans_start_opt.sh" 2>&1
  echo
  echo "### 完成"
} 2>&1 | tee "$OUT"
