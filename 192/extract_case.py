#!/usr/bin/env python3
"""Extract key trace metrics for one case (ixsys + torch), stdlib only.

两个输入二选一或都给：
  --ixsys <case>/<case>.ixsys.ptrace     （同目录有 <case>.json 取 bench duration）
  --torch <case>/trace                   （rank*.pt.trace.json*）

口径复刻 analysis/cpu_exposed_9c/{case_window_idle,ixsys_bubble,torch_case_stats}.py：
  ixsys: 窗口 = 主图序列末尾回推压测时长；忙 = union(kernel, graph)；空泡 = 窗口 - 忙
         decode 步 / prefill 长步（period>26ms 且图外 kernel 合计>5ms）分开统计
  torch: cudaGraphLaunch 按 5ms 分组为步；inter-gap = sync 返回到下一 graph launch，
         扣掉仍在执行的图外 kernel 才是 device-idle

输出 JSON（stdout）。
"""
import argparse
import collections
import glob
import gzip
import json
import os
import sqlite3
import statistics
import sys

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
def ixsys_case(ptrace, bench_duration=None):
    db = sqlite3.connect("file:%s?mode=ro" % ptrace, uri=True)
    if bench_duration is None:
        case = os.path.basename(ptrace).split(".ixsys")[0]
        p = os.path.join(os.path.dirname(os.path.abspath(ptrace)), case + ".json")
        if os.path.exists(p):
            with open(p) as f:
                bench_duration = float(json.load(f)["duration"])

    devices = sorted({r[0] for r in db.execute(
        "select distinct deviceId from cuda_graph_data")})

    per_dev = []
    all_steps_kept = []
    for device in devices:
        g = db.execute(
            "select ts,dur,processId from cuda_graph_data where deviceId=?",
            (device,)).fetchall()
        cand = [(t, d, p) for t, d, p in g if d >= MIN_GRAPH_MS * 1e6]
        if not cand:
            per_dev.append({"device": device, "error": "no main graph"})
            continue
        pid = collections.Counter(p for _, _, p in cand).most_common(1)[0][0]
        main = sorted((t, d) for t, d, p in cand if p == pid)
        small = sorted((t, d) for t, d, p in g if d < MIN_GRAPH_MS * 1e6 and p == pid)
        kernels = sorted(db.execute(
            "select ts,dur from cuda_kernel_data where deviceId=?", (device,)).fetchall())
        lo = main[0][0]
        hi = main[-1][0] + main[-1][1]
        kts = [t for t, _ in kernels]
        import bisect
        steps = []
        for idx in range(len(main) - 1):
            s0, d0 = main[idx]
            s1 = main[idx + 1][0]
            a = bisect.bisect_left(kts, s0)
            b = bisect.bisect_left(kts, s1)
            ka = kernels[a:b]
            sa = [(t, d) for t, d in small if s0 <= t < s1]
            # step_metrics
            iv = [(s0, s0 + d0)] + [(t, t + d) for t, d in ka] + [(t, t + d) for t, d in sa]
            idle = (s1 - s0) - merged(iv)
            tail = ka + sa
            if tail:
                hs = s0 + d0
                he = max(t + d for t, d in tail)
                hull = he - hs
                tail_busy = merged([(t, t + d) for t, d in tail])
                gap = max(hull - tail_busy, 0.0)
                post = max(s1 - he, 0.0)
            else:
                gap = post = 0.0
            outside = sum(d for _, d in ka)
            period = s1 - s0
            is_long = period > LONG_STEP_MS * 1e6 and outside > LONG_STEP_KERNEL_MS * 1e6
            # step start offset from lo, ms
            steps.append({
                "start_ms": (s0 - lo) / 1e6,
                "kind": "long" if is_long else "decode",
                "period_ms": period / 1e6,
                "main_ms": d0 / 1e6,
                "tail_ms": (sum(d for _, d in sa) + outside) / 1e6,
                "tail_gap_ms": gap / 1e6,
                "post_ms": post / 1e6,
                "idle_ms": idle / 1e6,
                "off_kernels": len(ka),
            })
        full_window_s = (hi - lo) / 1e9
        if bench_duration:
            start_ms = max(full_window_s * 1e3 - bench_duration * 1e3, 0.0)
        else:
            start_ms = 0.0
        kept = [s for s in steps if s["start_ms"] >= start_ms - 1e-6]
        win_s = full_window_s - start_ms / 1e3

        def agg(ss):
            if not ss:
                return None
            return {
                "n": len(ss),
                "period_s": sum(s["period_ms"] for s in ss) / 1e3,
                "main_s": sum(s["main_ms"] for s in ss) / 1e3,
                "tail_s": sum(s["tail_ms"] for s in ss) / 1e3,
                "idle_s": sum(s["idle_ms"] for s in ss) / 1e3,
                "tail_gap_s": sum(s["tail_gap_ms"] for s in ss) / 1e3,
                "post_s": sum(s["post_ms"] for s in ss) / 1e3,
            }

        dec = [s for s in kept if s["kind"] == "decode"]
        lng = [s for s in kept if s["kind"] == "long"]
        med = {}
        for k in ("period_ms", "main_ms", "tail_ms", "tail_gap_ms", "post_ms", "idle_ms"):
            med[k] = statistics.median([s[k] for s in dec]) if dec else None
        lmed = {}
        for k in ("period_ms", "main_ms", "tail_ms", "tail_gap_ms", "post_ms", "idle_ms"):
            lmed[k] = statistics.median([s[k] for s in lng]) if lng else None

        # window-level composition (device): busy union of graph+kernels in [window lo, hi]
        wlo = lo + int(start_ms * 1e6)
        # use kernels/graphs inside [wlo, hi]
        kg = db.execute(
            "select ts,dur from cuda_kernel_data where deviceId=? and ts>=? and ts<?",
            (device, wlo, hi)).fetchall()
        gg = db.execute(
            "select ts,dur from cuda_graph_data where deviceId=? and ts>=? and ts<?",
            (device, wlo, hi)).fetchall()
        busy = merged([(t, t + d) for t, d in kg] + [(t, t + d) for t, d in gg])
        idle_w = (hi - wlo) - busy
        step_idle = sum(s["idle_ms"] for s in kept) * 1e6
        if step_idle:
            idle_w = step_idle
        graph_sum = sum(d for _, d in gg)
        kernel_sum = sum(d for _, d in kg)
        # graph main vs small
        gmain = sum(d for t, d in gg if d >= MIN_GRAPH_MS * 1e6)
        gsmall = graph_sum - gmain

        per_dev.append({
            "device": device,
            "full_window_s": full_window_s,
            "window_start_offset_s": start_ms / 1e3,
            "window_s": win_s,
            "window_idle_s": idle_w / 1e9,
            "window_idle_pct": 100.0 * idle_w / (win_s * 1e9) if win_s else None,
            "window_busy_s": busy / 1e9,
            "graph_sum_s": graph_sum / 1e9,
            "graph_main_sum_s": gmain / 1e9,
            "graph_small_sum_s": gsmall / 1e9,
            "kernel_sum_s": kernel_sum / 1e9,
            "steps": len(kept),
            "decode": agg(dec),
            "long": agg(lng),
            "median_decode": med,
            "median_long": lmed,
        })
        all_steps_kept.append((device, kept))

    ok = [d for d in per_dev if "error" not in d]
    agg_out = None
    if ok:
        ws = sum(d["window_s"] for d in ok)
        ws_sum = sum(d["window_idle_s"] for d in ok)
        decs = [d["decode"] for d in ok if d["decode"]]
        lngs = [d["long"] for d in ok if d["long"]]
        def a(field, lst):
            return sum(x[field] for x in lst) if lst else None
        agg_out = {
            "devices": len(ok),
            "window_s_total": ws,
            "window_s_mean": ws / len(ok),
            "idle_s_total": ws_sum,
            "idle_pct": 100.0 * ws_sum / ws if ws else None,
            "idle_pct_min": min(d["window_idle_pct"] for d in ok),
            "idle_pct_max": max(d["window_idle_pct"] for d in ok),
            "decode_steps_total": sum(x["n"] for x in decs) if decs else 0,
            "decode_period_s_total": a("period_s", decs),
            "decode_main_s_total": a("main_s", decs),
            "decode_tail_s_total": a("tail_s", decs),
            "decode_idle_s_total": a("idle_s", decs),
            "decode_tail_gap_s_total": a("tail_gap_s", decs),
            "decode_post_s_total": a("post_s", decs),
            "long_steps_total": sum(x["n"] for x in lngs) if lngs else 0,
            "long_period_s_total": a("period_s", lngs),
            "long_main_s_total": a("main_s", lngs),
            "long_tail_s_total": a("tail_s", lngs),
            "long_idle_s_total": a("idle_s", lngs),
            "long_tail_gap_s_total": a("tail_gap_s", lngs),
            "long_post_s_total": a("post_s", lngs),
            "graph_sum_s_total": sum(d["graph_sum_s"] for d in ok),
            "graph_main_sum_s_total": sum(d["graph_main_sum_s"] for d in ok),
            "graph_small_sum_s_total": sum(d["graph_small_sum_s"] for d in ok),
            "kernel_sum_s_total": sum(d["kernel_sum_s"] for d in ok),
            "median_decode_mean": {
                k: statistics.mean([d["median_decode"][k] for d in ok
                                    if d["median_decode"][k] is not None])
                for k in ("period_ms", "main_ms", "tail_ms", "tail_gap_ms", "post_ms", "idle_ms")
            },
            "median_long_mean": {
                k: statistics.mean([d["median_long"][k] for d in ok
                                    if d["median_long"][k] is not None])
                for k in ("period_ms", "main_ms", "tail_ms", "tail_gap_ms", "post_ms", "idle_ms")
                if any(d["median_long"][k] is not None for d in ok)
            },
        }

    # kernel breakdown device0 over window
    kbreak = None
    if ok:
        d0 = ok[0]
        wlo = int((d0["full_window_s"] - d0["window_s"]) * 1e9) + 0
        # recompute lo/hi for device 0: main graph sequence
        g = db.execute("select ts,dur,processId from cuda_graph_data where deviceId=?", (d0["device"],)).fetchall()
        cand = [(t, d, p) for t, d, p in g if d >= MIN_GRAPH_MS * 1e6]
        pid = collections.Counter(p for _, _, p in cand).most_common(1)[0][0]
        main = sorted((t, d) for t, d, pp in cand if pp == pid)
        lo = main[0][0]; hi = main[-1][0] + main[-1][1]
        wlo = lo + int(d0["window_start_offset_s"] * 1e9)
        rows = db.execute(
            "select n.name, k.dur from cuda_kernel_data k join function_name_map n on n.id=k.name_id "
            "where k.deviceId=? and k.ts>=? and k.ts<?", (d0["device"], wlo, hi)).fetchall()
        tot = collections.Counter(); cnt = collections.Counter()
        for name, dur in rows:
            tot[name] += dur; cnt[name] += 1
        cat = collections.Counter()
        for name, dur in rows:
            nl = name.lower()
            if 'allreduce' in nl or 'comm' in nl: key = 'comm/allreduce'
            elif 'gemm' in nl or 'gemv' in nl: key = 'gemm/gemv'
            elif 'rms' in nl or 'norm' in nl: key = 'norm'
            elif 'quant' in nl: key = 'quant'
            elif 'elementwise' in nl: key = 'elementwise'
            elif 'copy' in nl: key = 'copy'
            else: key = 'other'
            cat[key] += dur
        kbreak = {
            "device": d0["device"],
            "total_s": sum(tot.values()) / 1e9,
            "count": len(rows),
            "categories_s": {k: v / 1e9 for k, v in cat.items()},
            "top": [{"name": n[:90], "s": v / 1e9, "count": cnt[n]}
                    for n, v in tot.most_common(20)],
        }
    return {"bench_duration_s": bench_duration, "aggregate": agg_out,
            "per_device": per_dev, "kernel_breakdown_dev0": kbreak}


# ===================== torch part =====================
def torch_one_trace(path, detailed=False):
    with gzip.open(path, "rt") as g:
        ev = json.load(g)["traceEvents"]
    kev = [e for e in ev if e.get("cat") == "kernel" and e.get("ph") == "X"]
    devs = collections.Counter((e.get("args") or {}).get("device") for e in kev).most_common(1)
    dev = devs[0][0] if devs else None
    kernels = [(e["ts"], e["ts"] + e["dur"]) for e in kev
               if (e.get("args") or {}).get("device") == dev]
    rt = [e for e in ev if e.get("cat") == "cuda_runtime" and e.get("ph") == "X"]
    gl = [e for e in rt if e["name"] == "cudaGraphLaunch"]
    out = {"file": os.path.basename(path)}
    if not gl:
        out["error"] = "no cudaGraphLaunch"
        return out
    tid = collections.Counter(e["tid"] for e in gl).most_common(1)[0][0]
    gl = sorted(e["ts"] for e in gl if e["tid"] == tid)
    syncs = sorted((e["ts"], e["ts"] + e.get("dur", 0.0)) for e in rt
                   if e["name"] in ("cudaStreamSynchronize", "cudaDeviceSynchronize")
                   and e["tid"] == tid)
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
        cats = collections.Counter(); catn = collections.Counter()
        for e in ev:
            c = e.get("cat")
            if c and e.get("ph") == "X":
                cats[c] += e.get("dur", 0.0); catn[c] += 1
        out["host_ev_cat_s"] = {k: v / 1e6 for k, v in cats.items()}
        out["host_ev_cat_n"] = dict(catn)
        rt_sums = collections.Counter(); rt_cnt = collections.Counter()
        for e in rt:
            rt_sums[e["name"]] += e.get("dur", 0.0); rt_cnt[e["name"]] += 1
        out["cuda_runtime_top"] = [
            {"name": n, "s": v / 1e6, "count": rt_cnt[n]}
            for n, v in rt_sums.most_common(12)]
        # top cpu_op by total dur
        co = [e for e in ev if e.get("cat") == "cpu_op" and e.get("ph") == "X"]
        cs = collections.Counter(); cc = collections.Counter()
        for e in co:
            cs[e["name"]] += e.get("dur", 0.0); cc[e["name"]] += 1
        out["cpu_op_top"] = [
            {"name": n[:80], "s": v / 1e6, "count": cc[n]}
            for n, v in cs.most_common(12)]
        # visible kernel top
        ks = collections.Counter(); kc = collections.Counter()
        for e in kev:
            ks[e["name"]] += e.get("dur", 0.0); kc[e["name"]] += 1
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
        # kernel busy: weighted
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
    ap.add_argument("--ixsys", default=None)
    ap.add_argument("--torch", default=None)
    ap.add_argument("--bench-duration", type=float, default=None)
    ap.add_argument("--out", default=None)
    args = ap.parse_args()
    out = {}
    if args.ixsys:
        try:
            out["ixsys"] = ixsys_case(args.ixsys, args.bench_duration)
        except Exception as e:
            out["ixsys"] = {"error": str(e)}
    if args.torch:
        try:
            out["torch"] = torch_case(args.torch)
        except Exception as e:
            out["torch"] = {"error": str(e)}
    txt = json.dumps(out, indent=2, ensure_ascii=False)
    if args.out:
        with open(args.out, "w") as f:
            f.write(txt)
        print("wrote", args.out, len(txt), "bytes")
    else:
        print(txt)


if __name__ == "__main__":
    sys.exit(main())
