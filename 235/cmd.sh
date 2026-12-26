#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（只起 8-10 秒短时负载采样）。
#   1) 235 负载态 GPU 时钟/功耗采样（同 32 同脚本，短时 matmul 负载，不改配置）；
#   2) 235 单线程 CPU 微基准（同 32 同脚本，用于核对 H 领先幅度 1.7-1.8× 是否合理）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PYBIN=/home/z00992651/opt/corex311/bin/python3

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 负载态 GPU 时钟 + CPU 单线程微基准"
  echo

  echo "===== 0. 前置：空闲态 GPU / 负载 ====="
  ixsmi 2>&1 | grep -E "MiB /|No running" | head -8
  uptime
  echo

  echo "===== 1. CPU 单线程微基准（同 32，pin 0 核，py3.11）====="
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
python3 --version
docker exec -i "$CT" "$PYBIN" --version
for i in 1 2 3; do
  echo -n "run $i: "
  docker exec -i -e PIN=0 "$CT" env -u PYTHONPATH "$PYBIN" - < /tmp/micro_cpu.py 2>&1 | tr '\n' ' '; echo
done
echo

  echo "===== 2. GPU 负载态时钟/功耗采样（GPU0，8s matmul，同 32）====="
  docker exec -i "$CT" env -u PYTHONPATH -u PYTHONHOME "$PYBIN" - 0 8 <<'PY' &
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
    echo "sample $i: $(ixsmi --query-gpu=index,clocks.sm,clocks.mem,temperature.gpu,gpu.power.draw --format=csv,noheader -i 0 2>&1)"
    sleep 1
  done
  wait $LP
  echo

  echo "===== 3. 空闲态时钟（对照）====="
  ixsmi --query-gpu=index,clocks.sm,clocks.mem,temperature.gpu,gpu.power.draw --format=csv,noheader -i 0 2>&1
  echo
  echo "===== 4. 当前进程 / 占用 ====="
  ixsmi 2>&1 | grep -E "MiB /|No running" | head -8
  pgrep -af 'api_server|vllmBench' | grep -v "^$$ " | head -5 || true
  echo
  echo "### 完成：235 负载态时钟 + CPU 微基准"
} 2>&1 | tee "$OUT"
