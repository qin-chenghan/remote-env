#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**（短时 GPU 负载采样）。A3：在 235 上把 microbench 的额外开销拆到具体 API：
#   纯 stream.sync / 纯 event.sync / 两者 / 单图 vs 双图 / 空图 / 小图；
#   全部不做 host 忙等（先排除调度干扰），每组 200 轮取中位+p10/p90。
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
  echo "### 只读：A3 microbench 拆分（sync vs evsync / 单图 vs 双图 / 空图 / 小图）"
  echo

  echo "===== 1. 预检 ====="
  if [ -n "$IX" ]; then timeout 15 "$IX" 2>&1 | sed -n '1,40p'; fi
  uptime
  ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo "8848/8849 free"
  echo

  cat > /home/qch/micro_api.py <<'PY'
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

def loop(name, graphs, mode, dev, iters=200):
    stream = torch.cuda.current_stream()
    for g in graphs:
        for _ in range(15):
            g.replay()
            stream.synchronize() if mode != "evsync" else torch.cuda.Event().record(stream)
    wall = []; a = []; b = []
    for _ in range(iters):
        t0 = time.perf_counter()
        for g in graphs:
            g.replay()
        t1 = time.perf_counter()
        if mode in ("sync", "both"):
            stream.synchronize()
        t2 = time.perf_counter()
        if mode in ("evsync", "both"):
            e = torch.cuda.Event(); e.record(stream); e.synchronize()
        t3 = time.perf_counter()
        if mode == "both":
            a.append((t2 - t1) * 1e3); b.append((t3 - t2) * 1e3)
        elif mode == "sync":
            a.append((t2 - t1) * 1e3)
        else:
            b.append((t3 - t1) * 1e3)
        wall.append((t3 - t0) * 1e3)
    print("%-26s mode=%-6s dev=%.3f wall_med=%.3f p10=%.3f p90=%.3f%s" % (
        name, mode, dev, med(wall), pct(wall, .1), pct(wall, .9),
        (" a_med=%.3f" % med(a)) if a else (" b_med=%.3f" % med(b)) if b else ""), flush=True)

dev = int(sys.argv[1]) if len(sys.argv) > 1 else 0
torch.cuda.set_device(dev)
print("torch", torch.__version__, "decode seg: tests run all variants with host=0", flush=True)

sz = 4096
a = torch.randn(sz, sz, dtype=torch.bfloat16, device="cuda")
b = torch.randn(sz, sz, dtype=torch.bfloat16, device="cuda")
g0 = build_graph(0, a, b)
g1 = build_graph(1, a, b)
g3 = build_graph(3, a, b)
g4 = build_graph(4, a, b)
g7 = build_graph(7, a, b)
d0, d1, d3, d4, d7 = dev_time(g0), dev_time(g1), dev_time(g3), dev_time(g4), dev_time(g7)
print("dev: g0=%.3f g1=%.3f g3=%.3f g4=%.3f g7=%.3f (g3+g4=%.3f)" % (d0, d1, d3, d4, d7, d3 + d4), flush=True)

loop("g0 (empty)", [g0], "sync", d0)
loop("g0 (empty)", [g0], "evsync", d0)
loop("g1 (small)", [g1], "sync", d1)
loop("g1 (small)", [g1], "evsync", d1)
loop("g7", [g7], "sync", d7)
loop("g7", [g7], "evsync", d7)
loop("g7", [g7], "both", d7)
loop("g3+g4", [g3, g4], "sync", d3 + d4)
loop("g3+g4", [g3, g4], "evsync", d3 + d4)
loop("g3+g4", [g3, g4], "both", d3 + d4)
PY
  echo

  echo "===== 2. 跑（GPU 2,3 / CPU 192-287）====="
  docker exec -e CUDA_VISIBLE_DEVICES=2,3 "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; taskset -c 192-287 $PYBIN /home/qch/micro_api.py 0" 2>&1 | tail -20
  echo
  echo "### 完成：A3 microbench API 拆分"
} 2>&1 | tee "$OUT"
