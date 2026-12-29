#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（短时 GPU 负载采样）。A4：950 的同步额外开销到底跟什么有关：
#   - 图内 matmul 个数（kernel 数）固定总时长 ~10ms：1×large / 2 / 4 / 8 / 28×small
#   - 图时长固定（g7）但尺寸不同（1024 / 2048 / 4096）
#   - 图内 kernel 数很少但很长（大尺寸 8192）
#   只测 sync（host=0），200 轮中位 + p10/p90。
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
  echo "### 只读：A4 — 950 同步额外开销 vs 图内 kernel 数 / 时长 / 尺寸"
  echo

  echo "===== 1. 预检 ====="
  if [ -n "$IX" ]; then timeout 15 "$IX" 2>&1 | sed -n '1,40p'; fi
  uptime
  ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo "8848/8849 free"
  echo

  cat > /home/qch/micro_kcount.py <<'PY'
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

def dev_time(g, n=30):
    ev = []
    for _ in range(n):
        s = torch.cuda.Event(enable_timing=True); e = torch.cuda.Event(enable_timing=True)
        s.record(); g.replay(); e.record(); torch.cuda.synchronize()
        ev.append(s.elapsed_time(e))
    return med(ev)

def loop(name, g, dev, iters=200):
    stream = torch.cuda.current_stream()
    for _ in range(15):
        g.replay(); stream.synchronize()
    wall = []; syn = []
    for _ in range(iters):
        t0 = time.perf_counter(); g.replay(); t1 = time.perf_counter()
        stream.synchronize(); t2 = time.perf_counter()
        syn.append((t2 - t1) * 1e3); wall.append((t2 - t0) * 1e3)
    print("%-30s dev=%.3f wall_med=%.3f p10=%.3f p90=%.3f extra=%.3f sync_med=%.3f" % (
        name, dev, med(wall), pct(wall, .1), pct(wall, .9), med(wall) - dev, med(syn)), flush=True)

dev = int(sys.argv[1]) if len(sys.argv) > 1 else 0
torch.cuda.set_device(dev)
print("torch", torch.__version__, flush=True)

# 尺寸 4096：按 kernel 数（matmul 个数）扫，总时长 ~10.9ms 用 7 个，另测 1/2/14/28 个看趋势
a = torch.randn(4096, 4096, dtype=torch.bfloat16, device="cuda")
b = torch.randn(4096, 4096, dtype=torch.bfloat16, device="cuda")
for k in (1, 2, 4, 7, 14):
    g = build_graph(k, a, b)
    loop("4096 x%d mm" % k, g, dev_time(g))

# 尺寸 2048：matmul 更小，需要更多 kernel 凑时长
a2 = torch.randn(2048, 2048, dtype=torch.bfloat16, device="cuda")
b2 = torch.randn(2048, 2048, dtype=torch.bfloat16, device="cuda")
for k in (4, 16, 30):
    g = build_graph(k, a2, b2)
    loop("2048 x%d mm" % k, g, dev_time(g))

# 尺寸 8192：单 kernel 很长
a8 = torch.randn(8192, 8192, dtype=torch.bfloat16, device="cuda")
b8 = torch.randn(8192, 8192, dtype=torch.bfloat16, device="cuda")
for k in (1, 2):
    g = build_graph(k, a8, b8)
    loop("8192 x%d mm" % k, g, dev_time(g))

# 尺寸 1024：很小的 kernel 很多
a1 = torch.randn(1024, 1024, dtype=torch.bfloat16, device="cuda")
b1 = torch.randn(1024, 1024, dtype=torch.bfloat16, device="cuda")
for k in (4, 16):
    g = build_graph(k, a1, b1)
    loop("1024 x%d mm" % k, g, dev_time(g))
PY
  echo

  echo "===== 2. 跑（GPU 2,3 / CPU 192-287）====="
  docker exec -e CUDA_VISIBLE_DEVICES=2,3 "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; taskset -c 192-287 $PYBIN /home/qch/micro_kcount.py 0" 2>&1 | tail -25
  echo
  echo "### 完成：A4 kernel 数/时长/尺寸扫描"
} 2>&1 | tee "$OUT"
