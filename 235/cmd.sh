#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。上次 kill -9 后 8848 残留 TIME_WAIT 导致 base 端口预检误判失败；
#       已修 TP2 脚本端口预检（SO_REUSEADDR），并在启链前等待 8848/8849 可绑。
#       本轮：重新部署 TP2 脚本 + force_stop_and_start，清旧进程后重启 base/opt 并行链。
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
  echo "### 写入：端口预检修复后重启 TP2 base/opt 并行链"
  echo

  echo "===== 部署脚本 ====="
  cp -f "$TP2/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_base_tp2.sh"
  cp -f "$TP2/vllmBench_lite_opt_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh"
  cp -f "$TP2/chain_235_tp2_parallel.sh" "$P/chain_235_tp2_parallel.sh"
  cp -f "$TP2/force_stop_and_start.sh" "$P/force_stop_and_start.sh"
  chmod +x "$P/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh" "$P/chain_235_tp2_parallel.sh" "$P/force_stop_and_start.sh"
  bash -n "$P/vllmBench_lite_base_tp2.sh" && bash -n "$P/vllmBench_lite_opt_tp2.sh" && bash -n "$P/chain_235_tp2_parallel.sh" && bash -n "$P/force_stop_and_start.sh" && echo "syntax OK"
  grep -n 'SO_REUSEADDR' "$P/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh" | head -4

  echo
  echo "===== 执行（容器内） ====="
  docker exec "$CT" bash -lc "bash $P/force_stop_and_start.sh" 2>&1
  echo
  echo "### 完成"
} 2>&1 | tee "$OUT"
