#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。停掉 235 当前 TP2 串行链（只停本链进程），改用 base/opt 并行：
#   base: GPU 0,1 + CPU 0-95   + PORT 8848
#   opt : GPU 2,3 + CPU 192-287 + PORT 8849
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
  echo "### 写入：切到 235 TP2 base/opt 并行链"
  echo

  echo "===== 1. 停掉当前串行链（仅本链进程） ====="
  docker exec "$CT" bash -lc "
    pgrep -af 'chain_235_tp2.sh|vllmBench_lite_.*_tp2.sh' | head -5
    # 只停 chain 和本链 vllmBench tp2 脚本
    for pid in \$(pgrep -f 'chain_235_tp2.sh' || true); do kill \$pid 2>/dev/null || true; done
    for pid in \$(pgrep -f 'vllmBench_lite_.*_tp2.sh' || true); do kill \$pid 2>/dev/null || true; done
    sleep 3
    # 再清本链残留的 api_server（必须带 qwen3-8b-w8a8 模型路径，避免误伤他人）
    for pid in \$(pgrep -af 'api_server' | awk '/qwen3-8b-w8a8/ {print \$1}'); do
      kill \$pid 2>/dev/null || true
      sleep 2
      kill -9 \$pid 2>/dev/null || true
    done
    sleep 2
    echo '-- 残留进程 --'
    pgrep -af 'chain_235_tp2|vllmBench_lite_.*_tp2|api_server' | head -5 || echo '无'
  " 2>&1 | head -25

  echo
  echo "===== 2. 清理本次串行 smoke/base/opt 半成品目录 ====="
  docker exec "$CT" bash -lc "
    ls -dt $P/vllmBench-tp2/* 2>/dev/null | head -5
    rm -rf $P/vllmBench-tp2/tp2-opt-smoke_* $P/vllmBench-tp2/tp2-base_* $P/vllmBench-tp2/tp2-opt_2* 2>/dev/null || true
    echo '-- 剩余 --'; ls -dt $P/vllmBench-tp2/* 2>/dev/null | head -5
  " 2>&1 | head -15

  echo
  echo "===== 3. 部署并行链脚本 + 预检 ====="
  cp -f "$TP2/chain_235_tp2_parallel.sh" "$P/chain_235_tp2_parallel.sh"
  chmod +x "$P/chain_235_tp2_parallel.sh"
  bash -n "$P/chain_235_tp2_parallel.sh" && echo "syntax OK"
  docker exec "$CT" bash -lc "
    ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo '8848/8849 free'
    ls -l /home/models/qwen3-8b-w8a8/model.safetensors
  " 2>&1 | head -5
  /usr/local/corex/bin/ixsmi 2>/dev/null | grep -E 'MiB /' | head -6 || ixsmi 2>/dev/null | grep -E 'MiB /' | head -6

  echo
  echo "===== 4. 后台启动 base/opt 并行链 ====="
  docker exec "$CT" bash -lc "
    cd $P
    nohup bash $P/chain_235_tp2_parallel.sh > $P/chain_235_tp2_par_nohup.log 2>&1 &
    echo started pid=\$!
  " 2>&1
  sleep 12
  echo "-- parallel log --"
  docker exec "$CT" bash -lc "ls -t $P/chain_235_tp2_par_*.log 2>/dev/null | head -1 | xargs -r tail -6" 2>&1
  echo "-- 进程 --"
  docker exec "$CT" bash -lc "pgrep -af 'chain_235_tp2_parallel|vllmBench_lite_.*_tp2|api_server' | head -8" 2>&1
  echo "-- 端口 --"
  docker exec "$CT" bash -lc "ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]'" 2>&1
  echo
  echo "### 完成：235 TP2 base/opt 并行链已启动"
} 2>&1 | tee "$OUT"
