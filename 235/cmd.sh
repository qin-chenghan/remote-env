#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（仅起 8 秒短时 matmul 负载采样，不写文件）。
#   诊断 235 上 12-28 两次 base torch 128/128 异常（kernel 普遍慢 ~50%）：
#   1) 当前 GPU 温度/功耗/时钟（空闲态）+ 负载态采样；
#   2) dmesg 里 iluvatar/thermal/fan/ECC 异常；
#   3) 同 12-26 的 8s matmul 基准（12-26：GPU0 5378 iters/8s；32：5377）；
#   4) 同 12-26 的 CPU 单线程微基准。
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
  echo "### 只读：235 GPU 温度/降频诊断 + 8s matmul 基准"
  echo

  echo "===== 0. 空闲态 GPU ====="
  "$IX" 2>&1 | sed -n '1,80p'
  echo "-- query 全卡 --"
  "$IX" --query-gpu=index,temperature.gpu,clocks.sm,clocks.mem,gpu.power.draw --format=csv 2>&1 | head -10
  echo "-- 可选字段试探（失败不影响上面）--"
  "$IX" --query-gpu=index,temperature.memory,power.draw,fan.speed --format=csv 2>&1 | head -10
  echo "-- dmesg 温度/风扇/ECC 相关（最近 200 行过滤）--"
  dmesg 2>/dev/null | grep -iE 'iluvatar|thermal|fan|throttl|ecc|overheat|awdt' | tail -15 || echo "(无)"
  echo "-- 传感器 --"
  command -v sensors >/dev/null && sensors 2>&1 | head -30 || echo "(无 sensors)"
  echo "-- 负载 --"
  uptime
  echo

  echo "===== 1. GPU 负载态时钟/温度/功耗采样（GPU0，8s matmul，同 12-26）====="
  docker exec -i "$CT" "$PYBIN" - 0 8 <<'PY' &
import sys, time
gpus = [int(x) for x in sys.argv[1].split(",") if x.strip() != ""]
dur = float(sys.argv[2])
import torch
dev = gpus[0]
torch.cuda.set_device(dev)
x = torch.randn(4096, 4096, dtype=torch.bfloat16, device="cuda")
y = torch.randn(4096, 4096, dtype=torch.bfloat16, device="cuda")
torch.cuda.synchronize()
t0 = time.perf_counter(); n = 0
while time.perf_counter() - t0 < dur:
    z = x @ y
    torch.cuda.synchronize(); n += 1
print("matmul iters", n, "elapsed", round(time.perf_counter() - t0, 2), flush=True)
PY
  LP=$!
  sleep 3
  for i in 1 2 3 4 5 6; do
    echo "sample $i: $("$IX" --query-gpu=index,clocks.sm,clocks.mem,temperature.gpu,gpu.power.draw --format=csv,noheader -i 0 2>&1)"
    sleep 1
  done
  wait $LP
  echo "-- 负载后空闲态 --"
  "$IX" --query-gpu=index,clocks.sm,clocks.mem,temperature.gpu,gpu.power.draw --format=csv,noheader 2>&1
  echo

  echo "===== 2. CPU 单线程微基准（同 12-26）====="
  cat > /tmp/micro_cpu.py <<'PY'
import os, time
os.sched_setaffinity(0, {int(os.environ.get("PIN", "0"))})
d = {i: i for i in range(1024)}
def f(x):
    return x + 1
N = 3000000
t0 = time.perf_counter(); s = 0
for i in range(N):
    s = f(d[i & 1023])
t1 = time.perf_counter()
print("dict+call ns/iter", round((t1 - t0) / N * 1e9, 1))
class C: pass
c = C(); c.a = 1
t0 = time.perf_counter()
for i in range(N):
    s = c.a + c.a
t1 = time.perf_counter()
print("attr ns/iter", round((t1 - t0) / N * 1e9, 1))
t0 = time.perf_counter()
for i in range(N):
    s = i * 2 + 1
t1 = time.perf_counter()
print("int loop ns/iter", round((t1 - t0) / N * 1e9, 1))
PY
  for i in 1 2 3; do
    echo -n "run $i: "
    docker exec -i -e PIN=0 "$CT" "$PYBIN" - < /tmp/micro_cpu.py 2>&1 | tr '\n' ' '; echo
  done
  echo
  echo "### 完成：235 GPU 温度/降频诊断"
} 2>&1 | tee "$OUT"
