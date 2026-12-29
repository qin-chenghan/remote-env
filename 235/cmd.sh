#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（短时 GPU 负载采样）。A5：细扫 950 的"12~13ms 阈值"：
#   4096 尺寸下 matmul 个数 5/6/7/8（~9/11/13/15 ms），另加 2 个时长锚点；
#   每档输出直方图分位（p10/p50/p75/p90/p95/p99/max）+ 超阈值轮数；
#   用 sync 自身时长与 events 双口径算 dev，核对 8192x2 的偏差。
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
  echo "### 只读：A5 — 细扫 4096 x5..x8 的时长阈值 + 分布 + dev 双口径"
  echo

  echo "===== 1. 预检 ====="
  if [ -n "$IX" ]; then timeout 15 "$IX" 2>&1 | sed -n '1,40p'; fi
  uptime
  ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo "8848/8849 free"
  echo

  cat > /home/qch/micro_sweep.py <<'PY'
import os, sys, time, statistics, torch

def med(v): return statistics.median(v)
def pct(v, q):
    s = sorted(v); return s[int(len(s) * q)]

def build_graph(n_mm, a, b):
    c = a @ b
    torch.cuda.synchronize()
    g = torch.cuda.CUDAGraph()
    with torch.cuda.graph(g):
        for _ in range(n_mm):
            c = a @ b
    return g

def dev_time_g(g, n=30):
    """graph 的 device 时间：events 夹住 replay（推荐，含全程）"""
    ev = []
    for _ in range(n):
        s = torch.cuda.Event(enable_timing=True); e = torch.cuda.Event(enable_timing=True)
        s.record(); g.replay(); e.record(); torch.cuda.synchronize()
        ev.append(s.elapsed_time(e))
    return med(ev)

def loop(name, g, d_ev, iters=300):
    stream = torch.cuda.current_stream()
    for _ in range(20):
        g.replay(); stream.synchronize()
    wall = []; syn = []
    for _ in range(iters):
        t0 = time.perf_counter(); g.replay(); t1 = time.perf_counter()
        stream.synchronize(); t2 = time.perf_counter()
        syn.append((t2 - t1) * 1e3); wall.append((t2 - t0) * 1e3)
    s = sorted(wall)
    extra = [x - d_ev for x in wall]
    big = sum(1 for x in extra if x > 0.3)
    print("%-14s dev_ev=%.3f wall p10=%.3f p50=%.3f p75=%.3f p90=%.3f p95=%.3f p99=%.3f max=%.3f | sync_p50=%.3f | extra>0.3ms:%d/%d" % (
        name, d_ev, pct(wall, .1), pct(wall, .5), pct(wall, .75), pct(wall, .9), pct(wall, .95), pct(wall, .99), max(wall),
        med(syn), big, iters), flush=True)

dev = int(sys.argv[1]) if len(sys.argv) > 1 else 0
torch.cuda.set_device(dev)
print("torch", torch.__version__, flush=True)

a = torch.randn(4096, 4096, dtype=torch.bfloat16, device="cuda")
b = torch.randn(4096, 4096, dtype=torch.bfloat16, device="cuda")
for k in (3, 5, 6, 7, 8, 9, 10):
    g = build_graph(k, a, b)
    d = dev_time_g(g)
    loop("4096 x%d" % k, g, d)

# 复核 A4 的 8192 x2 偏差：先报 dev_ev，再看 loop
a8 = torch.randn(8192, 8192, dtype=torch.bfloat16, device="cuda")
b8 = torch.randn(8192, 8192, dtype=torch.bfloat16, device="cuda")
for k in (1, 2):
    g = build_graph(k, a8, b8)
    d = dev_time_g(g)
    loop("8192 x%d" % k, g, d, iters=60)
PY
  echo

  echo "===== 2. 跑（GPU 2,3 / CPU 192-287）====="
  docker exec -e CUDA_VISIBLE_DEVICES=2,3 "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; taskset -c 192-287 $PYBIN /home/qch/micro_sweep.py 0" 2>&1 | tail -22
  echo
  echo "### 完成：A5 细扫"
} 2>&1 | tee "$OUT"
