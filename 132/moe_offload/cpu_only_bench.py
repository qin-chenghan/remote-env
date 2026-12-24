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
import os
import sys
import time

import numpy as np

from cpu_moe_compute import _kernels as ext

NUMA = 1


def make_cpu(threads, spread=1):
    config = ext.WorkerPoolConfig()
    config.subpool_count = 1
    config.subpool_numa_map = [NUMA]
    config.subpool_thread_count = [threads]
    cpus = ext.available_worker_pool_cpus([NUMA])
    if not cpus or not cpus[0]:
        raise SystemExit(f"no available worker CPUs on NUMA {NUMA}")
    if len(cpus[0]) < threads:
        raise SystemExit(f"NUMA {NUMA} has only {len(cpus[0])} physical cores, need {threads}")
    if spread > 1:
        chosen = [cpus[0][i * spread] for i in range(threads) if i * spread < len(cpus[0])]
        if len(chosen) < threads:
            raise SystemExit(f"NUMA {NUMA} too small for spread={spread}")
    else:
        chosen = cpus[0][:threads]
    config.subpool_cpus = [chosen]
    return ext.CPUInfer(config), chosen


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
    w13 = np.full((num_experts, g13, n13, 16), 0x11, dtype=np.uint8)
    w2 = np.full((num_experts, g2, n2, 16), 0x11, dtype=np.uint8)
    s13 = np.full((num_experts, n13, g13), 127, dtype=np.uint8)
    s2 = np.full((num_experts, n2, g2), 127, dtype=np.uint8)
    ptrs = [
        [w13.ctypes.data + e * w13[0].nbytes for e in range(num_experts)],
        [w2.ctypes.data + e * w2[0].nbytes for e in range(num_experts)],
        [s13.ctypes.data + e * s13[0].nbytes for e in range(num_experts)],
        [s2.ctypes.data + e * s2[0].nbytes for e in range(num_experts)],
    ]
    return ptrs, (w13, w2, s13, s2)


def load_real_weights(model_dir, layer, experts, hidden, intermediate):
    """`experts` may be an int (use ids 0..N-1) or an explicit list of expert ids."""
    expert_ids = list(range(experts)) if isinstance(experts, int) else list(experts)
    experts = len(expert_ids)
    """Load real MXFP4 weights for `experts` ids of one MoE layer into NZ layout.

    Safetensors layout (DeepSeek-V4.1-Flash-1017):
      layers.{L}.ffn.experts.{e}.w1.weight I8 [inter, hidden/2]   (fp4 packed, K=hidden)
      layers.{L}.ffn.experts.{e}.w1.scale  F8_E8M0 [inter, hidden/32]
      w3 same, w2.weight I8 [hidden, inter/2], w2.scale [hidden, inter/32]
    NZ layout expected by NZMOE:
      w13: [hidden/32, 2*inter, 16] uint8  (group g, row r -> 16 bytes = 32 fp4 values)
      w2 : [inter/32, hidden, 16]  uint8
      scale13: [2*inter, hidden/32] uint8   (row-major [n, groups])
      scale2 : [hidden, inter/32]  uint8
    """
    import json as _json
    from pathlib import Path as _Path

    root = _Path(model_dir)
    idx = _json.loads((root / "model.safetensors.index.json").read_text())["weight_map"]
    g13 = hidden // 32
    g2 = intermediate // 32
    n13 = 2 * intermediate
    n2 = hidden
    w13 = np.empty((experts, g13, n13, 16), dtype=np.uint8)
    w2 = np.empty((experts, g2, n2, 16), dtype=np.uint8)
    s13 = np.empty((experts, n13, g13), dtype=np.uint8)
    s2 = np.empty((experts, n2, g2), dtype=np.uint8)

    # gather needed tensors by shard
    need = {}
    for slot, e in enumerate(expert_ids):
        for w, shard, shape in (("w1", 0, (intermediate, hidden // 2)), ("w3", 0, (intermediate, hidden // 2)),
                                ("w2", 0, (hidden, intermediate // 2)),
                                ("w1", 1, (intermediate, g13)), ("w3", 1, (intermediate, g13)),
                                ("w2", 1, (hidden, g2))):
            name = f"layers.{layer}.ffn.experts.{e}.{w}.{'weight' if shard == 0 else 'scale'}"
            need.setdefault(idx[name], []).append((name, w, shard, shape))

    def read_tensor(fh, hdr, name):
        meta = hdr[name]
        beg, end = meta["data_offsets"]
        fh.seek(8 + hdr["__header_len__"] + beg)
        raw = fh.read(end - beg)
        dt = np.uint8 if meta["dtype"] in ("I8", "F8_E8M0", "U8", "F8_E4M3") else None
        if dt is None:
            raise SystemExit(f"unexpected dtype {meta['dtype']} for {name}")
        return np.frombuffer(raw, dtype=dt).reshape(meta["shape"])

    for shard_name, items in need.items():
        path = root / shard_name
        with open(path, "rb") as fh:
            hlen = int.from_bytes(fh.read(8), "little")
            hdr = _json.loads(fh.read(hlen))
            hdr["__header_len__"] = hlen
            for name, w, kind, shape in items:
                e = int(name.split(".")[4])
                slot = expert_ids.index(e)
                t = read_tensor(fh, hdr, name)
                if kind == 0:  # weight packed fp4: [rows, k/2] -> NZ [k/32, rows, 16]
                    rows, half_k = t.shape
                    t = t.reshape(rows, g13 if w != "w2" else g2, 16).transpose(1, 0, 2)
                    if w == "w1":
                        w13[slot, :, :intermediate, :] = t
                    elif w == "w3":
                        w13[slot, :, intermediate:, :] = t
                    else:
                        w2[slot] = t
                else:  # scale [rows, groups] -> row-major [rows, groups]
                    rows, groups = t.shape
                    if w == "w1":
                        s13[slot, :intermediate, :] = t
                    elif w == "w3":
                        s13[slot, intermediate:, :] = t
                    else:
                        s2[slot] = t
    ptrs = [
        [w13.ctypes.data + e * w13[0].nbytes for e in range(experts)],
        [w2.ctypes.data + e * w2[0].nbytes for e in range(experts)],
        [s13.ctypes.data + e * s13[0].nbytes for e in range(experts)],
        [s2.ctypes.data + e * s2[0].nbytes for e in range(experts)],
    ]
    return ptrs, (w13, w2, s13, s2)


def pct(vals, p):
    vals = sorted(vals)
    return vals[min(len(vals) - 1, int((len(vals) - 1) * p))]


def perf(args):
    threads = args.threads
    cpu, bound = make_cpu(threads, args.spread)
    t0 = time.perf_counter()
    expert_ids = list(range(args.experts))
    if args.expert_ids:
        expert_ids = [int(x) for x in args.expert_ids.split(",")]
    elif args.random_experts:
        rs = np.random.default_rng(args.seed)
        expert_ids = sorted(rs.choice(384, size=args.experts, replace=False).tolist())
    if args.real:
        ptrs, keep = load_real_weights(args.real, args.layer, expert_ids, args.hidden, args.intermediate)
    else:
        ptrs, keep = make_weights(args.experts, args.hidden, args.intermediate)
    rss = 0
    for line in open("/proc/self/status"):
        if line.startswith("VmRSS:"):
            rss = int(line.split()[1])
    print(json.dumps({"event": "weights", "gb": round(sum(a.nbytes for a in keep) / 1e9, 2),
                      "expert_ids": expert_ids if len(expert_ids) <= 16 else expert_ids[:16],
                      "alloc_s": round(time.perf_counter() - t0, 2),
                      "rss_gb": round(rss / 1e6, 2),
                      "cpus": bound,
                      "main_affinity": sorted(os.sched_getaffinity(0))[:8]}), flush=True)
    moe = ext.moe.NZMOE(cpu.backend_, 0, args.hidden, args.intermediate,
                        args.topk, args.max_tokens, ptrs)
    rng = np.random.default_rng(args.seed)
    for tokens in args.tokens:
        if args.zero:
            ids_np = np.full((tokens, args.topk), -1, dtype=np.int64)
        elif args.unique_experts:
            ids_np = np.array([[(t * args.topk + k) % len(expert_ids) for k in range(args.topk)]
                               for t in range(tokens)], dtype=np.int64)
        else:
            # slots into the loaded expert list (which may be a random subset)
            ids_np = np.array([rng.choice(len(expert_ids), args.topk, replace=False)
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


def bw_worker(procs, size_bytes, iters, cpu, barrier, q):
    if cpu is not None:
        os.sched_setaffinity(0, {cpu})
    src = np.ones(size_bytes, dtype=np.uint8)
    dst = np.empty_like(src)
    np.copyto(dst, src)
    barrier.wait()
    t0 = time.perf_counter()
    for _ in range(iters):
        np.copyto(dst, src)
    dt = time.perf_counter() - t0
    q.put((size_bytes * 2 * iters / dt / 1e9, sorted(os.sched_getaffinity(0))[:4]))


def bw(args):
    import multiprocessing as mp

    size = int(args.mb * 1e6)
    cpus = args.cpus
    if cpus is None:
        allcpus = ext.available_worker_pool_cpus([NUMA])[0]
        cpus = allcpus[:args.procs]
    barrier = mp.Barrier(args.procs)
    q = mp.Queue()
    ps = [mp.Process(target=bw_worker, args=(args.procs, size, args.iters, cpus[i], barrier, q))
          for i in range(args.procs)]
    for p in ps:
        p.start()
    per = [q.get() for _ in ps]
    for p in ps:
        p.join()
    total = sum(x[0] for x in per)
    print(json.dumps({"event": "bw", "procs": args.procs, "mb": args.mb, "iters": args.iters,
                      "cpus": cpus, "aggregate_gbs": round(total, 1),
                      "per_proc_gbs": [round(x[0], 1) for x in per]}), flush=True)


def once(args):
    cpu, bound = make_cpu(args.threads, args.spread)
    if args.real:
        ptrs, keep = load_real_weights(args.real, args.layer, args.experts, args.hidden, args.intermediate)
    else:
        ptrs, keep = make_weights(args.experts, args.hidden, args.intermediate)
    moe = ext.moe.NZMOE(cpu.backend_, 0, args.hidden, args.intermediate,
                        args.topk, args.max_tokens, ptrs)
    tokens = args.tokens[0]
    rng = np.random.default_rng(12345)
    ids_np = np.array([[(t * args.topk + k) % args.experts for k in range(args.topk)]
                       for t in range(tokens)], dtype=np.int64)
    routes_np = rng.random((tokens, args.topk)).astype(np.float32)
    routes_np /= routes_np.sum(axis=1, keepdims=True)
    inp = (rng.standard_normal((tokens, args.hidden)) * 0.5).astype(np.float32)
    inp_bf = inp.view(np.uint32).astype(np.uint64)
    inp_bf = ((inp_bf >> 16) & 0xffff).astype(np.uint16)  # truncate to bf16 bits
    out = np.zeros((tokens, args.hidden), dtype=np.uint16)
    count = C.c_int(tokens)
    task = moe.forward_task(C.addressof(count), args.topk, ids_np.ctypes.data,
                            routes_np.ctypes.data, inp_bf.ctypes.data, out.ctypes.data, False)
    cpu.submit(task)
    cpu.sync()
    np.save(args.out, out)
    print(json.dumps({"event": "once", "out": args.out, "shape": list(out.shape),
                      "nonzero": int(np.count_nonzero(out)), "sum": float(out.astype(np.float64).sum())}))


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("smoke")
    o = sub.add_parser("once")
    o.add_argument("--threads", type=int, default=1)
    o.add_argument("--spread", type=int, default=1)
    o.add_argument("--tokens", type=lambda s: [int(x) for x in s.split(",")], default=[1])
    o.add_argument("--experts", type=int, default=6)
    o.add_argument("--hidden", type=int, default=5120)
    o.add_argument("--intermediate", type=int, default=2304)
    o.add_argument("--topk", type=int, default=6)
    o.add_argument("--max-tokens", type=int, default=48)
    o.add_argument("--real", default=None)
    o.add_argument("--layer", type=int, default=0)
    o.add_argument("--out", required=True)
    b = sub.add_parser("bw")
    b.add_argument("--procs", type=int, default=4)
    b.add_argument("--mb", type=float, default=17.7)
    b.add_argument("--iters", type=int, default=200)
    b.add_argument("--cpus", type=lambda s: [int(x) for x in s.split(",")], default=None)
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
    p.add_argument("--real", default=None,
                   help="model dir: load real MXFP4 weights for --experts experts of --layer")
    p.add_argument("--layer", type=int, default=0)
    p.add_argument("--unique-experts", action="store_true",
                   help="deterministic distinct expert ids (t*topk+k) instead of random")
    p.add_argument("--zero", action="store_true",
                   help="all routes invalid (active=0): measures submit/sync overhead only")
    p.add_argument("--spread", type=int, default=1,
                   help="pick worker CPUs spaced by this stride across the NUMA inventory (1 = consecutive)")
    p.add_argument("--expert-ids", default=None,
                   help="comma-separated real expert ids to load (overrides --experts); slots are 0..len-1")
    p.add_argument("--random-experts", action="store_true",
                   help="load --experts random distinct expert ids from 0..383 (seeded by --seed)")
    p.add_argument("--seed-sweep", default=None,
                   help="comma-separated seeds: repeat perf with each seed (random expert set + routes)")
    args = parser.parse_args()
    if args.cmd == "smoke":
        sys.exit(smoke())
    if args.cmd == "bw":
        bw(args)
    elif args.cmd == "once":
        once(args)
    elif args.seed_sweep:
        import copy
        for sd in [int(x) for x in args.seed_sweep.split(",")]:
            a = copy.copy(args)
            a.seed = sd
            print(json.dumps({"event": "seed", "seed": sd}), flush=True)
            perf(a)
    else:
        perf(args)


if __name__ == "__main__":
    main()
