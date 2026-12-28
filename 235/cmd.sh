#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（起短时 GPU 负载采样，不写数据）。A 验证：最小 CUDA 循环
#   (graph replay + cudaStreamSynchronize) 对比 235 上不同 GPU/绑核：
#   - GPU 2,3 + CPU 192-287（opt 基线配置）
#   - GPU 2,3 + CPU 192-255（64 线程）
#   - GPU 0,1 + CPU 0-95  （base 基线配置）
#   每个配置测：graph 设备时长(events)、每轮 replay+sync 墙钟、sync 调用时长、replay 调用时长。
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
  echo "### 只读：A 验证 — 最小 graph replay + stream sync 循环"
  echo

  echo "===== 1. 预检 ====="
  if [ -n "$IX" ]; then timeout 15 "$IX" 2>&1 | sed -n '1,40p'; fi
  uptime
  ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' || echo "8848/8849 free"

  cat > /tmp/micro_sync.py <<'PY'
import os, sys, time, statistics, torch

def med(v): return statistics.median(v)

def bench_graph(dev, k_mm, iters=300, label=""):
    torch.cuda.set_device(dev)
    torch.cuda.synchronize()
    a = torch.randn(1024, 1024, dtype=torch.bfloat16, device="cuda")
    b = torch.randn(1024, 1024, dtype=torch.bfloat16, device="cuda")
    c = a @ b
    torch.cuda.synchronize()
    g = torch.cuda.CUDAGraph()
    with torch.cuda.graph(g):
        for _ in range(k_mm):
            c = a @ b
    for _ in range(20):
        g.replay(); torch.cuda.synchronize()
    ev_t = []
    for _ in range(30):
        s = torch.cuda.Event(enable_timing=True); e = torch.cuda.Event(enable_timing=True)
        s.record(); g.replay(); e.record(); torch.cuda.synchronize()
        ev_t.append(s.elapsed_time(e))
    stream = torch.cuda.current_stream()
    wall = []; syn = []; rep = []
    for i in range(iters):
        t0 = time.perf_counter(); g.replay(); t1 = time.perf_counter(); stream.synchronize(); t2 = time.perf_counter()
        rep.append((t1 - t0) * 1e3); syn.append((t2 - t1) * 1e3); wall.append((t2 - t0) * 1e3)
    print("%-30s graph k=%-2d dev=%.3fms wall=%.3f sync=%.3f replay=%.3f | wall p10=%.3f p90=%.3f" % (
        label, k_mm, med(ev_t), med(wall), med(syn), med(rep),
        sorted(wall)[len(wall)//10], sorted(wall)[len(wall)*9//10]), flush=True)

def bench_nograph(dev, k_mm, iters=300, label=""):
    torch.cuda.set_device(dev)
    a = torch.randn(1024, 1024, dtype=torch.bfloat16, device="cuda")
    b = torch.randn(1024, 1024, dtype=torch.bfloat16, device="cuda")
    c = a @ b
    torch.cuda.synchronize()
    stream = torch.cuda.current_stream()
    wall = []; syn = []; rep = []
    for i in range(iters):
        t0 = time.perf_counter()
        for _ in range(k_mm): c = a @ b
        t1 = time.perf_counter()
        stream.synchronize()
        t2 = time.perf_counter()
        rep.append((t1 - t0) * 1e3); syn.append((t2 - t1) * 1e3); wall.append((t2 - t0) * 1e3)
    print("%-30s plain k=%-2d wall=%.3f sync=%.3f launch=%.3f | wall p10=%.3f p90=%.3f" % (
        label, k_mm, med(wall), med(syn), med(rep),
        sorted(wall)[len(wall)//10], sorted(wall)[len(wall)*9//10]), flush=True)

dev = int(sys.argv[1]) if len(sys.argv) > 1 else 0
lab = sys.argv[2] if len(sys.argv) > 2 else ""
print("torch", torch.__version__, "pin", sorted(os.sched_getaffinity(0))[:2], "...", len(os.sched_getaffinity(0)), "cpus", flush=True)
for k in (0, 1, 4, 8):
    bench_graph(dev, k, label=lab)
for k in (1, 8):
    bench_nograph(dev, k, label=lab)
PY
  echo

  run_cfg() {
    local gpus="$1" cpus="$2" tag="$3"
    echo "===== cfg: $tag (CUDA_VISIBLE_DEVICES=$gpus, taskset $cpus) ====="
    docker exec -e CUDA_VISIBLE_DEVICES="$gpus" "$CT" bash -lc "unset PYTHONPATH PYTHONHOME; taskset -c $cpus $PYBIN /home/qch/micro_sync.py 0 '$tag'" 2>&1 | tail -8
    echo
  }
  # copy script into container-visible path
  cp /tmp/micro_sync.py /home/qch/micro_sync.py
  run_cfg "2,3" "192-287" "gpu23_cpu192-287(96thr)"
  run_cfg "2,3" "192-255" "gpu23_cpu192-255(64thr)"
  run_cfg "0,1" "0-95" "gpu01_cpu0-95(96thr)"
  echo "### 完成：A 验证最小循环"
} 2>&1 | tee "$OUT"
