#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。A5d：排查 235 GPU 时钟抖动（负载下 1150–1400 MHz、功耗 140–185W，温度 46–51°C）：
#   - ixsmi -q 全量（Power Limit / Max Clocks / Throttle / Temp）
#   - ixsmi --query-supported-clocks
#   - dmesg iluvatar/thermal/throttle 告警
#   - 当前/近期 GPU 进程、是否是他人任务 / 曾被设过时钟或功耗
#   - 空载与 10s 轻载再采样一次，确认是否恢复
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
  echo "### 只读：A5d — 排查 235 GPU 时钟抖动"
  echo

  echo "===== 1. ixsmi -q（GPU 0-3 全量字段）====="
  for g in 0 1 2 3; do
    echo "-- GPU $g --"
    "$IX" -q -i "$g" 2>&1 | grep -iE "Bus Id|Power|Clocks|SM |Memory|Temp|Throttle|Perf|Fan|Ecc|Util|Max" | head -40
  done
  echo

  echo "===== 2. 支持时钟 / 查询上限 ====="
  "$IX" --query-supported-clocks=memory,gpu --format=csv 2>&1 | head -20
  "$IX" --query-gpu=index,clocks.max.sm,clocks.max.mem,clocks.sm,clocks.mem,gpu.power.draw,power.draw --format=csv 2>&1 | head -8
  echo

  echo "===== 3. dmesg 告警 ====="
  dmesg 2>/dev/null | grep -iE "iluvatar|throttl|freq|power|thermal|AER|pcie.*err|timeout" | tail -25 || echo "(无)"
  echo

  echo "===== 4. 进程与 GPU 占用 ====="
  "$IX" 2>&1 | sed -n '1,40p'
  ps -eo pid,user,etime,pcpu,cmd | grep -iE "ixsmi|--gc|--pl|vllm|api_server|ixsys|python3" | grep -v grep | head -15
  uptime
  echo

  echo "===== 5. 空载 5s + 10s 负载再采样（GPU2）====="
  echo "idle: $("$IX" --query-gpu=index,clocks.sm,temperature.gpu,gpu.power.draw --format=csv,noheader -i 2 2>&1)"
  docker exec -e CUDA_VISIBLE_DEVICES=2,3 "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; $PYBIN - <<'PY' &
import torch, time
a = torch.randn(4096, 4096, dtype=torch.bfloat16, device='cuda')
b = torch.randn(4096, 4096, dtype=torch.bfloat16, device='cuda')
t0 = time.time(); n = 0
while time.time() - t0 < 10:
    c = a @ b; torch.cuda.synchronize(); n += 1
print('iters', n, flush=True)
PY" > /tmp/load235d.log 2>&1 &
  sleep 2
  for i in 1 2 3 4 5; do
    echo "t$i: $("$IX" --query-gpu=index,clocks.sm,temperature.gpu,gpu.power.draw --format=csv,noheader -i 2 2>&1)"
    sleep 2
  done
  wait
  cat /tmp/load235d.log 2>/dev/null | tail -2
  echo
  echo "### 完成：A5d 时钟排查"
} 2>&1 | tee "$OUT"
