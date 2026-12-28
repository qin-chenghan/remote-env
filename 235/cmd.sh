#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（短时 GPU 负载采样）。A2 验证：放大版最小循环，模拟真实 decode 步
#   - 设备：1 个 ~10.5 ms 的图（4096² bf16 matmul ×7）或 2 个图（×3 + ×4，同 opt 的 2 次 graph launch）
#   - 相位：replay → [host 忙等 0.85 ms 模拟 H] → stream.sync → [event.sync]
#   量 wall、sync、launch、wall−dev（固定开销），分布 p10/p50/p90。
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
  echo "### 只读：A2 放大版最小循环（device ~10.5ms graph + host busy + sync）"
  echo

  echo "===== 1. 预检 ====="
  if [ -n "$IX" ]; then timeout 15 "$IX" 2>&1 | sed -n '1,40p'; fi
  uptime
  ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo "8848/8849 free"
  echo

  cat > /home/qch/micro_big.py <<'PY'
import os, sys, time, statistics, torch

def med(v): return statistics.median(v)

def busy(ms):
    end = time.perf_counter() + ms / 1000.0
    x = 0
    while time.perf_counter() < end:
        x += 1
    return x

def build_graph(n_mm, a, b, size):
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
        s = torch.cuda.Event(enable_timing=True)
        e = torch.cuda.Event(enable_timing=True)
        s.record(); g.replay(); e.record(); torch.cuda.synchronize()
        ev.append(s.elapsed_time(e))
    return med(ev)

def loop(name, graphs, host_ms, do_event, iters=200):
    stream = torch.cuda.current_stream()
    for g in graphs:
        for _ in range(15):
            g.replay(); stream.synchronize()
    wall = []; syn = []; rep = []; evs = []
    for _ in range(iters):
        t0 = time.perf_counter()
        for g in graphs:
            g.replay()
        t1 = time.perf_counter()
        if host_ms > 0:
            busy(host_ms)
        t2 = time.perf_counter()
        stream.synchronize()
        t3 = time.perf_counter()
        if do_event:
            e = torch.cuda.Event()
            e.record(stream)
            e.synchronize()
        t4 = time.perf_counter()
        rep.append((t1 - t0) * 1e3); syn.append((t3 - t2) * 1e3)
        wall.append((t4 - t0) * 1e3)
    s = sorted(wall)
    p = lambda q: s[int(len(s) * q)]
    print("%-34s host=%.2fms n=%d wall_med=%.3f p10=%.3f p90=%.3f sync_med=%.3f launch_med=%.3f" % (
        name, host_ms, iters, med(wall), p(.1), p(.9), med(syn), med(rep)), flush=True)

dev = int(sys.argv[1]) if len(sys.argv) > 1 else 0
lab = sys.argv[2] if len(sys.argv) > 2 else ""
torch.cuda.set_device(dev)
print("=== %s: torch %s, affinity cpus=%d ===" % (lab, torch.__version__, len(os.sched_getaffinity(0))), flush=True)
size = 4096
a = torch.randn(size, size, dtype=torch.bfloat16, device="cuda")
b = torch.randn(size, size, dtype=torch.bfloat16, device="cuda")

# 2 graphs: 3 + 4 matmuls  (~4.5ms + ~6ms ≈ 10.5ms)
g3 = build_graph(3, a, b, size)
g4 = build_graph(4, a, b, size)
g7 = build_graph(7, a, b, size)
d3, d4, d7 = dev_time(g3), dev_time(g4), dev_time(g7)
print("dev graph: g3=%.3fms g4=%.3fms g7=%.3fms (sum g3+g4=%.3f)" % (d3, d4, d7, d3 + d4), flush=True)

loop("g7 sync", [g7], 0, False)
loop("g7 busy0.85 sync", [g7], 0.85, False)
loop("g3+g4 sync+evsync", [g3, g4], 0, True)
loop("g3+g4 busy0.85 sync+evsync", [g3, g4], 0.85, True)
PY
  echo

  run_cfg() {
    local gpus="$1" cpus="$2" tag="$3"
    echo "===== cfg: $tag (CUDA_VISIBLE_DEVICES=$gpus, taskset $cpus) ====="
    docker exec -e CUDA_VISIBLE_DEVICES="$gpus" "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; taskset -c $cpus $PYBIN /home/qch/micro_big.py 0 '$tag'" 2>&1 | tail -12
    echo
  }
  run_cfg "2,3" "192-287" "gpu23_cpu192-287(96thr)"
  run_cfg "2,3" "192-255" "gpu23_cpu192-255(64thr)"
  echo "### 完成：A2 放大版最小循环"
} 2>&1 | tee "$OUT"
