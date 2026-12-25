#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。235 部署 TP2 串行链（冒烟→base 9case→opt 9case）并在容器内后台启动。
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
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：235 TP2 串行链部署 + 后台启动"
  echo

  echo "===== 1. 部署 chain 脚本 + 更新 TP2 脚本 ====="
  cp -f "$TP2/chain_235_tp2.sh" "$P/chain_235_tp2.sh"
  cp -f "$TP2/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_base_tp2.sh"
  cp -f "$TP2/vllmBench_lite_opt_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh"
  chmod +x "$P/chain_235_tp2.sh" "$P/vllmBench_lite_base_tp2.sh" "$P/vllmBench_lite_opt_tp2.sh"
  bash -n "$P/chain_235_tp2.sh" && bash -n "$P/vllmBench_lite_base_tp2.sh" && bash -n "$P/vllmBench_lite_opt_tp2.sh" && echo "syntax OK"

  echo
  echo "===== 2. 预检（GPU / 8848 / 模型） ====="
  ixsmi 2>/dev/null | grep -E "MiB /" | head -6 || /usr/local/corex/bin/ixsmi 2>/dev/null | grep -E "MiB /" | head -6
  docker exec "$CT" bash -lc "
    ss -lnt 2>/dev/null | grep 8848 || echo '8848 free'
    ls -l /home/models/qwen3-8b-w8a8/model.safetensors
    pgrep -af 'vllmBench_lite|api_server' | head -3 || echo '无残留 vllm 进程'
  " 2>&1 | head -10

  echo
  echo "===== 3. 容器内后台启动串行链 ====="
  docker exec "$CT" bash -lc "
    cd $P
    rm -rf $P/vllmBench-tp2/tp2-opt-smoke_*
    nohup bash $P/chain_235_tp2.sh > $P/chain_235_tp2_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 10
  echo "-- chain log --"
  docker exec "$CT" bash -lc "ls -t $P/chain_235_tp2_*.log 2>/dev/null | head -1 | xargs -r tail -8" 2>&1
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'chain_235_tp2|vllmBench_lite_.*tp2|api_server' | head -5" 2>&1
  echo
  echo "### 完成：235 TP2 串行链已后台启动"
} 2>&1 | tee "$OUT"
