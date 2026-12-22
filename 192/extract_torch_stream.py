#!/usr/bin/env python3
"""Streaming torch trace extractor: same output JSON as extract_case.py --torch.
Reads gzip trace event-by-event (no whole-file json.load -> no 40GB RSS)."""
import argparse
import collections
import glob
import gzip
import json
import os
import statistics
import sys
import ijson

MIN_GRAPH_MS = 5.0
LONG_STEP_MS = 26.0
LONG_STEP_KERNEL_MS = 5.0
GROUP_GAP_US = 5000.0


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
        else:
            ce = max(ce, e)
    return total + (ce - cs)


# ===================== ixsys part =====================

def stream_events(path):
    try:
        backend = ijson.get_backend("yajl2_c")
    except Exception:
        backend = None
    with gzip.open(path, "rb") as fh:
        if backend is not None:
            yield from backend.items(fh, "traceEvents.item")
        else:
            yield from ijson.items(fh, "traceEvents.item")


def torch_one_trace(path, detailed=False):
    kev = []
    rt = []
    cpu = []
    cat_dur = collections.Counter()
    cat_n = collections.Counter()
    for e in stream_events(path):
        if e.get("ph") != "X":
            continue
        cat = e.get("cat")
        dur = e.get("dur", 0.0)
        if cat == "kernel":
            kev.append((float(e["ts"]), float(dur), (e.get("args") or {}).get("device"), e.get("name", "")))
        elif cat == "cuda_runtime":
            rt.append((e.get("name"), float(e["ts"]), float(dur), e.get("tid")))
        elif cat == "cpu_op":
            cpu.append((e.get("name", ""), float(dur)))
        if detailed and cat:
            cat_dur[cat] += float(dur)
            cat_n[cat] += 1
    devs = collections.Counter(d for _, _, d, _ in kev).most_common(1)
    dev = devs[0][0] if devs else None
    kernels = [(t, t + d) for t, d, dv, _ in kev if dv == dev]
    gl = [e for e in rt if e[0] == "cudaGraphLaunch"]
    out = {"file": os.path.basename(path)}
    if not gl:
        out["error"] = "no cudaGraphLaunch"
        return out
    tid = collections.Counter(e[3] for e in gl).most_common(1)[0][0]
    gl = sorted(e[1] for e in gl if e[3] == tid)
    syncs = sorted((e[1], e[1] + e[2]) for e in rt
                   if e[0] in ("cudaStreamSynchronize", "cudaDeviceSynchronize") and e[3] == tid)
    steps = [[gl[0]]]
    for t in gl[1:]:
        if t - steps[-1][-1] > GROUP_GAP_US:
            steps.append([t])
        else:
            steps[-1].append(t)
    periods = [steps[i + 1][0] - steps[i][0] for i in range(len(steps) - 1)]
    gaps, gap_idle = [], []
    si = 0
    for i in range(len(steps) - 1):
        l0, l1 = steps[i][0], steps[i + 1][0]
        while si < len(syncs) and syncs[si][1] < l0:
            si += 1
        end = None
        j = si
        while j < len(syncs) and syncs[j][0] < l1:
            if syncs[j][1] >= l0:
                end = syncs[j][1]
                break
            j += 1
        if end is not None:
            gap = max(l1 - end, 0.0)
            busy = merged([(max(ks, end), min(ke, l1)) for ks, ke in kernels
                           if ke > end and ks < l1])
            idle = max(gap - busy, 0.0)
            gaps.append(gap)
            gap_idle.append(idle)
    span = gl[-1] - gl[0]
    kbusy = merged(kernels)
    kspan = (max(e for _, e in kernels) - min(s for s, _ in kernels)) if kernels else 0.0
    sync_wait = sum(e - s for s, e in syncs)
    out.update({
        "graph_launches": len(gl),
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
    })
    if detailed:
        out["host_ev_cat_s"] = {k: v / 1e6 for k, v in cat_dur.items()}
        out["host_ev_cat_n"] = dict(cat_n)
        rt_sums = collections.Counter(); rt_cnt = collections.Counter()
        for name, ts, dur, ttid in rt:
            rt_sums[name] += dur; rt_cnt[name] += 1
        out["cuda_runtime_top"] = [
            {"name": n, "s": v / 1e6, "count": rt_cnt[n]}
            for n, v in rt_sums.most_common(12)]
        cs = collections.Counter(); cc = collections.Counter()
        for name, dur in cpu:
            cs[name] += dur; cc[name] += 1
        out["cpu_op_top"] = [
            {"name": n[:80], "s": v / 1e6, "count": cc[n]}
            for n, v in cs.most_common(12)]
        ks = collections.Counter(); kc = collections.Counter()
        for ts, dur, dv, name in kev:
            ks[name] += dur; kc[name] += 1
        out["kernel_top"] = [
            {"name": n[:80], "s": v / 1e6, "count": kc[n]}
            for n, v in ks.most_common(12)]
    return out


def torch_case(trace_dir, detailed=True):
    files = sorted(glob.glob(os.path.join(trace_dir, "rank*.pt.trace.json*")))
    res = []
    for i, f in enumerate(files):
        try:
            res.append(torch_one_trace(f, detailed=(detailed and i == 0)))
        except Exception as e:
            res.append({"file": os.path.basename(f), "error": str(e)})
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
