#!/usr/bin/env python3
"""Regex streaming torch trace extractor (fast on 13GB traces).

Scans decompressed bytes with anchored regexes; aggregates in streaming fashion
(no per-event json parsing, no huge lists). Output shape matches
extract_case.py --torch (plus _events counters).
"""
import argparse
import collections
import glob
import gzip
import json
import os
import re
import statistics
import sys
import time

GROUP_GAP_US = 5000.0
ESC = rb'(?:[^"\\]|\\.)*'
RE_K = re.compile(rb'"ph": "X", "cat": "kernel", "name": "(' + ESC + rb')", "pid": \d+, "tid": \d+,\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_R = re.compile(rb'"ph": "X", "cat": "cuda_runtime", "name": "(' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_C = re.compile(rb'"ph": "X", "cat": "cpu_op", "name": "(' + ESC + rb')", "pid": \d+, "tid": \d+,\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_DEV = re.compile(rb'"device": (\d+)')


def merged(iv):
    if not iv:
        return 0.0
    iv = sorted(iv)
    total = 0.0
    cs, ce = iv[0]
    for s, e in iv[1:]:
        if s > ce:
            total += ce - cs
            cs, ce = s, e
        elif e > ce:
            ce = e
    total += ce - cs
    return total


def torch_one_trace(path):
    kdev = collections.Counter()
    kern_by_dev = collections.defaultdict(list)   # dev -> [(ts, dur)]
    ksum = collections.Counter(); kcnt = collections.Counter()
    syncs = []; gl = []; gl_tid = collections.Counter()
    rsum = collections.Counter(); rcnt = collections.Counter()
    csum = collections.Counter(); ccnt = collections.Counter()
    nk = nr = nc = 0
    tail = b""
    with gzip.open(path, "rb") as g:
        while True:
            b = g.read(1 << 24)
            if not b:
                break
            buf = tail + b
            last = 0
            for m in RE_K.finditer(buf):
                nm = m.group(1).decode("utf-8", "replace")
                ts = float(m.group(2)); dur = float(m.group(3))
                dm = RE_DEV.search(buf, m.end(), min(m.end() + 3000, len(buf)))
                dev = int(dm.group(1)) if dm else -1
                kdev[dev] += 1
                kern_by_dev[dev].append((ts, ts + dur))
                ksum[nm] += dur; kcnt[nm] += 1
                nk += 1; last = max(last, m.end())
                if dm: last = max(last, dm.end())
            for m in RE_R.finditer(buf):
                nm = m.group(1).decode("utf-8", "replace")
                tid = int(m.group(2)); ts = float(m.group(3)); dur = float(m.group(4))
                rsum[nm] += dur; rcnt[nm] += 1
                nr += 1; last = max(last, m.end())
                if nm == "cudaGraphLaunch":
                    gl.append((ts, tid)); gl_tid[tid] += 1
                elif nm in ("cudaStreamSynchronize", "cudaDeviceSynchronize"):
                    syncs.append((tid, ts, ts + dur))
            for m in RE_C.finditer(buf):
                nm = m.group(1).decode("utf-8", "replace")
                dur = float(m.group(3))
                csum[nm] += dur; ccnt[nm] += 1
                nc += 1; last = max(last, m.end())
            keep = 4096
            if last > len(buf) - keep:
                tail = b""
            else:
                tail = buf[-keep:]
    # pick device with most main-graph kernels -> just take the one with most kernels
    dev = kdev.most_common(1)[0][0] if kdev else None
    kernels = kern_by_dev.get(dev, [])
    out = {"file": os.path.basename(path),
           "_events": {"kernel": nk, "cuda_runtime": nr, "cpu_op": nc, "kernels_dev": kdev.most_common(3)}}
    if not gl:
        out["error"] = "no cudaGraphLaunch"
        return out
    tid = gl_tid.most_common(1)[0][0]
    gl_ts = sorted(t for t, tt in gl if tt == tid)
    syn = sorted((s, e) for tt, s, e in syncs if tt == tid)
    steps = [[gl_ts[0]]]
    for t in gl_ts[1:]:
        if t - steps[-1][-1] > GROUP_GAP_US:
            steps.append([t])
        else:
            steps[-1].append(t)
    periods = [steps[i + 1][0] - steps[i][0] for i in range(len(steps) - 1)]
    # sort kernels by start once
    kernels.sort()
    k_starts = [k[0] for k in kernels]
    gaps = []; gap_idle = []
    import bisect
    syn_s = [s for s, _ in syn]
    si = 0
    for i in range(len(steps) - 1):
        l0, l1 = steps[i][0], steps[i + 1][0]
        si = bisect.bisect_left(syn_s, l0, si)
        end = None
        j = si
        while j < len(syn) and syn[j][0] < l1:
            if syn[j][1] >= l0:
                end = syn[j][1]
                break
            j += 1
        if end is not None:
            gap = max(l1 - end, 0.0)
            lo = bisect.bisect_left(k_starts, end)
            busy_iv = []
            idx = lo
            while idx < len(kernels) and kernels[idx][0] < l1:
                ks, ke = kernels[idx]
                if ke > end and ks < l1:
                    busy_iv.append((max(ks, end), min(ke, l1)))
                idx += 1
            busy = merged(busy_iv)
            idle = max(gap - busy, 0.0)
            gaps.append(gap); gap_idle.append(idle)
    span = gl_ts[-1] - gl_ts[0]
    kbusy = merged(kernels)
    kspan = (kernels[-1][1] - kernels[0][0]) if kernels else 0.0
    sync_wait = sum(e - s for s, e in syn)
    out.update({
        "graph_launches": len(gl_ts),
        "steps": len(steps),
        "step_period_median_ms": (sorted(periods)[len(periods) // 2] / 1e3) if periods else None,
        "span_s": span / 1e6,
        "sync_wait_share_pct": 100.0 * sync_wait / span if span else None,
        "inter_gap_count": len(gaps),
        "inter_gap_s": sum(gaps) / 1e6,
        "inter_gap_share_pct": 100.0 * sum(gaps) / span if span else None,
        "inter_gap_median_ms": (sorted(gaps)[len(gaps) // 2] / 1e3) if gaps else None,
        "inter_gap_idle_s": sum(gap_idle) / 1e6,
        "inter_gap_idle_pct": 100.0 * sum(gap_idle) / span if span else None,
        "inter_gap_busy_pct": 100.0 * (sum(gaps) - sum(gap_idle)) / span if span else None,
        "kernel_busy_pct_of_span": 100.0 * kbusy / span if span else None,
        "kernel_busy_pct_of_kspan": 100.0 * kbusy / kspan if kspan else None,
        "kernels": len(kernels),
        "cuda_runtime_top": [{"name": n, "s": v / 1e6, "count": rcnt[n]} for n, v in rsum.most_common(12)],
        "cpu_op_top": [{"name": n[:80], "s": v / 1e6, "count": ccnt[n]} for n, v in csum.most_common(12)],
        "kernel_top": [{"name": n[:80], "s": v / 1e6, "count": kcnt[n]} for n, v in ksum.most_common(12)],
    })
    return out


def torch_case(trace_dir, detailed=True):
    files = sorted(glob.glob(os.path.join(trace_dir, "rank*.pt.trace.json*")))
    res = []
    for i, f in enumerate(files):
        t0 = time.time()
        try:
            r = torch_one_trace(f)
        except Exception as e:
            r = {"file": os.path.basename(f), "error": str(e)}
        r["_seconds"] = round(time.time() - t0, 1)
        res.append(r)
        print("done", os.path.basename(f), r.get("_seconds"), "s", file=sys.stderr, flush=True)
    ok = [r for r in res if "error" not in r and r.get("inter_gap_s") is not None]
    agg = None
    if ok:
        span = sum(r["span_s"] for r in ok)
        gap = sum(r["inter_gap_s"] for r in ok)
        idle = sum(r["inter_gap_idle_s"] for r in ok)
        kbusy = sum(r["kernel_busy_pct_of_span"] / 100.0 * r["span_s"] for r in ok)
        agg = {
            "ranks": len(ok),
            "span_s_total": span,
            "step_period_median_ms_mean": statistics.mean(
                [r["step_period_median_ms"] for r in ok if r.get("step_period_median_ms")]),
            "inter_gap_s_total": gap,
            "inter_gap_pct": 100.0 * gap / span,
            "inter_gap_pct_min": min(r["inter_gap_share_pct"] for r in ok),
            "inter_gap_pct_max": max(r["inter_gap_share_pct"] for r in ok),
            "inter_gap_idle_s_total": idle,
            "inter_gap_idle_pct": 100.0 * idle / span,
            "visible_kernel_busy_pct": 100.0 * kbusy / span,
            "sync_wait_share_pct_mean": statistics.mean(
                [r["sync_wait_share_pct"] for r in ok if r.get("sync_wait_share_pct") is not None]),
        }
    return {"aggregate": agg, "ranks": res}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--torch", required=True)
    ap.add_argument("--out", default=None)
    args = ap.parse_args()
    out = {"torch": torch_case(args.torch)}
    txt = json.dumps(out, indent=2, ensure_ascii=False)
    if args.out:
        with open(args.out, "w") as f:
            f.write(txt)
        print("wrote", args.out, len(txt), "bytes")
    else:
        print(txt)


if __name__ == "__main__":
    sys.exit(main())
