#!/usr/bin/env python3
"""CPU-only benchmark for cpu_moe_compute NZMOE kernel (no NPU / vLLM / torch).

Builds the plain `_kernels` extension (CPU_MOE_BUILD_ASCEND=OFF) and drives the
same native path the Ascend dispatcher uses: WorkerPoolConfig -> CPUInfer ->
NZMOE.forward_task -> submit/sync.

Usage:
  python3 cpu_only_bench.py smoke
  python3 cpu_only_bench.py perf --threads 4 --tokens 1,8,48 --iters 200
"""
import argparse
import ctypes as C
import json
import sys
import time

import numpy as np

from cpu_moe_compute import _kernels as ext

NUMA = 1


def make_cpu(threads):
    config = ext.WorkerPoolConfig()
    config.subpool_count = 1
    config.subpool_numa_map = [NUMA]
    config.subpool_thread_count = [threads]
    cpus = ext.available_worker_pool_cpus([NUMA])
    if not cpus or not cpus[0]:
        raise SystemExit(f"no available worker CPUs on NUMA {NUMA}")
    if len(cpus[0]) < threads:
        raise SystemExit(f"NUMA {NUMA} has only {len(cpus[0])} physical cores, need {threads}")
    config.subpool_cpus = [cpus[0][:threads]]
    return ext.CPUInfer(config), cpus[0][:threads]


def smoke():
    cpu, _ = make_cpu(2)
    dim = 64
    fields = []
    for rows in (2 * dim, dim):
        weights = (C.c_uint8 * (rows * dim // 2))()
        for row in range(rows):
            col = row % dim
            offset = (col // 32 * rows + row) * 16 + col % 32 // 2
            weights[offset] = 2 << (4 * (col % 2))
        fields.append(weights)
    for rows in (2 * dim, dim):
        fields.append((C.c_uint8 * (rows * dim // 32))(*([127] * (rows * dim // 32))))
    pointers = [[C.addressof(f)] for f in fields]
    moe = ext.moe.NZMOE(cpu.backend_, 0, dim, dim, 1, 2, pointers)
    count = C.c_int(2)
    ids = (C.c_int64 * 2)(0, -1)
    scores = (C.c_float * 2)(1, 1)
    inputs = (C.c_uint16 * (2 * dim))(*([0x3f80] * (2 * dim)))
    outputs = (C.c_uint16 * (2 * dim))()
    task = moe.forward_task(
        C.addressof(count), 1, C.addressof(ids), C.addressof(scores),
        C.addressof(inputs), C.addressof(outputs), False)
    cpu.submit(task)
    cpu.sync()
    ok = list(outputs[:dim]) == [0x3f40] * dim and list(outputs[dim:]) == [0] * dim
    print("smoke", "PASS" if ok else "FAIL",
          "active=", hex(outputs[0]), "skip=", hex(outputs[dim]))
    return 0 if ok else 1


def make_weights(num_experts, hidden, intermediate):
    g13 = hidden // 32
    g2 = intermediate // 32
    n13 = 2 * intermediate
    n2 = hidden
    w13 = np.zeros((num_experts, g13, n13, 16), dtype=np.uint8)
    w2 = np.zeros((num_experts, g2, n2, 16), dtype=np.uint8)
    s13 = np.full((num_experts, n13, g13), 127, dtype=np.uint8)
    s2 = np.full((num_experts, n2, g2), 127, dtype=np.uint8)
    ptrs = [
        [w13.ctypes.data + e * w13[0].nbytes for e in range(num_experts)],
        [w2.ctypes.data + e * w2[0].nbytes for e in range(num_experts)],
        [s13.ctypes.data + e * s13[0].nbytes for e in range(num_experts)],
        [s2.ctypes.data + e * s2[0].nbytes for e in range(num_experts)],
    ]
    return ptrs, (w13, w2, s13, s2)


def pct(vals, p):
    vals = sorted(vals)
    return vals[min(len(vals) - 1, int((len(vals) - 1) * p))]


def perf(args):
    threads = args.threads
    cpu, bound = make_cpu(threads)
    t0 = time.perf_counter()
    ptrs, keep = make_weights(args.experts, args.hidden, args.intermediate)
    print(json.dumps({"event": "weights", "gb": round(sum(a.nbytes for a in keep) / 1e9, 2),
                      "alloc_s": round(time.perf_counter() - t0, 2),
                      "cpus": bound}), flush=True)
    moe = ext.moe.NZMOE(cpu.backend_, 0, args.hidden, args.intermediate,
                        args.topk, args.max_tokens, ptrs)
    rng = np.random.default_rng(args.seed)
    for tokens in args.tokens:
        ids_np = np.array([rng.choice(args.experts, args.topk, replace=False)
                           for _ in range(tokens)], dtype=np.int64)
        routes_np = rng.random((tokens, args.topk)).astype(np.float32)
        routes_np /= routes_np.sum(axis=1, keepdims=True)
        inp = np.zeros((tokens, args.hidden), dtype=np.uint16)
        out = np.zeros((tokens, args.hidden), dtype=np.uint16)
        count = C.c_int(tokens)
        ids_p = ids_np.ctypes.data
        routes_p = routes_np.ctypes.data
        inp_p = inp.ctypes.data
        out_p = out.ctypes.data
        task = moe.forward_task(C.addressof(count), args.topk, ids_p, routes_p, inp_p, out_p, False)
        for _ in range(args.warmup):
            cpu.submit(task)
            cpu.sync()
        samples = []
        for _ in range(args.iters):
            s = time.perf_counter_ns()
            cpu.submit(task)
            cpu.sync()
            samples.append((time.perf_counter_ns() - s) / 1000.0)
        print(json.dumps({
            "event": "perf", "threads": threads, "tokens": tokens,
            "iters": args.iters, "median_us": round(float(np.median(samples)), 1),
            "p10_us": round(pct(samples, 0.10), 1), "p90_us": round(pct(samples, 0.90), 1),
            "min_us": round(min(samples), 1), "max_us": round(max(samples), 1),
        }), flush=True)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("smoke")
    p = sub.add_parser("perf")
    p.add_argument("--threads", type=int, default=4)
    p.add_argument("--tokens", type=lambda s: [int(x) for x in s.split(",")], default=[1, 8, 48])
    p.add_argument("--iters", type=int, default=200)
    p.add_argument("--warmup", type=int, default=20)
    p.add_argument("--experts", type=int, default=384)
    p.add_argument("--hidden", type=int, default=5120)
    p.add_argument("--intermediate", type=int, default=2304)
    p.add_argument("--topk", type=int, default=6)
    p.add_argument("--max-tokens", type=int, default=48)
    p.add_argument("--seed", type=int, default=0)
    args = parser.parse_args()
    if args.cmd == "smoke":
        sys.exit(smoke())
    perf(args)


if __name__ == "__main__":
    main()
