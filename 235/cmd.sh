#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（除 25s 负载采样）。A5c：235 负载态 GPU 时钟/功耗稳定性 30s 采样
#   + 功耗限制/时钟上限查询（与 32 对照）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PYBIN=/home/z00992651/opt/corex311/bin/python3
IX="$(command -v ixsmi 2>/dev/null || true)"
[ -z "$IX" ] && [ -x /usr/local/corex/bin/ixsmi ] && IX=/usr/local/corex/bin/ixsmi

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：A5c — 235 负载态时钟/功耗稳定性（30s）+ 功率上限"
  echo

  echo "===== 1. 预检与电源设置 ====="
  "$IX" 2>&1 | sed -n '1,40p'
  echo "-- 功耗/时钟上限 --"
  "$IX" --query-gpu=index,power.limit,power.max_limit,power.default_limit,clocks.max.sm,clocks.max.mem,clocks.sm,clocks.mem,temperature.gpu,gpu.power.draw,power.draw --format=csv 2>&1 | head -6
  echo "-- 支持的时钟 --"
  "$IX" --query-supported-clocks=memory,gpu --format=csv 2>&1 | head -20
  echo "-- 温度/风扇 --"
  "$IX" --query-gpu=index,temperature.gpu,temperature.memory,fan.speed --format=csv 2>&1 | head -6
  echo "-- 驱动模块参数 --"
  for p in power itr_limit_perf itr_jpu_event_mode; do [ -r /sys/module/iluvatar/parameters/$p ] && echo "$p=$(cat /sys/module/iluvatar/parameters/$p)"; done
  echo
  echo "===== 2. 30s 负载采样（GPU2，4096 matmul 循环，每 2s 采一次）====="
  docker exec -e CUDA_VISIBLE_DEVICES=2,3 "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; $PYBIN - <<'PY' &
import torch, time
a = torch.randn(4096, 4096, dtype=torch.bfloat16, device='cuda')
b = torch.randn(4096, 4096, dtype=torch.bfloat16, device='cuda')
t0 = time.time(); n = 0
while time.time() - t0 < 25:
    c = a @ b; torch.cuda.synchronize(); n += 1
print('iters', n, flush=True)
PY" > /tmp/load235.log 2>&1 &
  sleep 2
  for i in $(seq 1 12); do
    echo "t$i: $("$IX" --query-gpu=index,clocks.sm,temperature.gpu,gpu.power.draw --format=csv,noheader -i 2 2>&1)"
    sleep 2
  done
  wait
  echo "-- load log --"; cat /tmp/load235.log 2>/dev/null | tail -2
  echo
  echo "### 完成：A5c 时钟稳定性"
} 2>&1 | tee "$OUT"
