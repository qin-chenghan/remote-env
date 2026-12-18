#!/usr/bin/env python3
"""按 decode 步 / prefill 长步 对 ixsys 窗口内 kernel 分桶，聚合通信 kernel。"""
import argparse, bisect, collections, json, os, sqlite3, statistics

MIN_GRAPH_MS = 5.0
LONG_STEP_MS = 26.0
LONG_STEP_KERNEL_MS = 5.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ptrace")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--top", type=int, default=25)
    args = ap.parse_args()
    db = sqlite3.connect("file:%s?mode=ro" % args.ptrace, uri=True)
    case = os.path.basename(args.ptrace).split(".ixsys")[0]
    jp = os.path.join(os.path.dirname(os.path.abspath(args.ptrace)), case + ".json")
    bench = float(json.load(open(jp))["duration"]) if os.path.exists(jp) else None

    names = dict(db.execute("select id,name from function_name_map").fetchall())
    devices = sorted({r[0] for r in db.execute("select distinct deviceId from cuda_graph_data")})
    out = []
    for dev in devices:
        g = db.execute("select ts,dur,processId from cuda_graph_data where deviceId=?", (dev,)).fetchall()
        cand = [(t, d, p) for t, d, p in g if d >= MIN_GRAPH_MS * 1e6]
        pid = collections.Counter(p for _, _, p in cand).most_common(1)[0][0]
        main = sorted((t, d) for t, d, p in cand if p == pid)
        lo = main[0][0]
        hi = main[-1][0] + main[-1][1]
        if bench:
            start = max((hi - lo) / 1e3 - bench * 1e9, 0)
        else:
            start = 0
        wlo = int(lo + start)

        kernels = db.execute(
            "select k.ts,k.dur,n.name from cuda_kernel_data k join function_name_map n on n.id=k.name_id "
            "where k.deviceId=? and k.ts>=? and k.ts<? order by k.ts", (dev, wlo, hi)).fetchall()
        # step intervals from main graph
        kts = [k[0] for k in kernels]
        bounds = []
        for idx in range(len(main) - 1):
            s0, d0 = main[idx]
            s1 = main[idx + 1][0]
            if s0 < wlo:
                continue
            a = bisect.bisect_left(kts, s0)
            b = bisect.bisect_left(kts, s1)
            outside = sum(k[1] for k in kernels[a:b])
            period = s1 - s0
            kind = "long" if (period > LONG_STEP_MS * 1e6 and outside > LONG_STEP_KERNEL_MS * 1e6) else "decode"
            bounds.append((s0, s1, kind))

        agg = {k: collections.defaultdict(lambda: [0, 0.0]) for k in ("decode", "long")}
        for ts, dur, name in kernels:
            i = bisect.bisect_right([b[0] for b in bounds], ts) - 1
            kind = bounds[i][2] if i >= 0 else "decode"
            if i >= 0 and ts >= bounds[i][1]:
                kind = bounds[i][2] if i == len(bounds) - 1 else bounds[i + 1][2]
            key = name[:90]
            agg[kind][key][0] += 1
            agg[kind][key][1] += dur

        steps = collections.Counter(b[2] for b in bounds)
        rec = {"device": dev, "steps": dict(steps)}
        for kind in ("decode", "long"):
            items = sorted(agg[kind].items(), key=lambda kv: -kv[1][1])
            rec[kind] = [{"name": n, "count": c, "s": s / 1e9, "us": s / c / 1e3 if c else 0}
                         for n, (c, s) in items[:args.top]]
            rec[kind + "_total_s"] = sum(v[1] for v in agg[kind].values()) / 1e9
        out.append(rec)

    if args.json:
        print(json.dumps(out, indent=1))
    else:
        for rec in out:
            print(f"device {rec['device']} steps={rec['steps']}")
            for kind in ("decode", "long"):
                print(f"  [{kind}] total kernel {rec[kind+'_total_s']:.3f}s")
                for it in rec[kind][:12]:
                    print(f"    {it['s']:7.3f}s n={it['count']:5d} {it['us']:7.1f}us  {it['name'][:60]}")


if __name__ == "__main__":
    main()
