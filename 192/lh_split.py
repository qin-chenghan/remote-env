#!/usr/bin/env python3
"""Per-case decode/prefill H and G split from litehost CSVs (stdlib only).

usage: lh_split.py <case_dir>  (contains rank*_pid*.csv)
Prints JSON: per rank + mean across ranks.
"""
import csv, glob, json, os, re, statistics, sys

SCOPE = re.compile(r'execute_context_(\d+)\((\d+)\)_generation_(\d+)\((\d+)\)')


def kind(scope):
    m = SCOPE.match(scope)
    if not m:
        return 'other'
    ctx = int(m.group(1))
    return 'prefill' if ctx > 0 else 'decode'


def one(path):
    rows = list(csv.DictReader(open(path)))
    out = {}
    for r in rows:
        out.setdefault(kind(r['scope']), []).append(r)
    res = {}
    for k, sub in out.items():
        T = sum(int(r['total_ns']) for r in sub)
        S = sum(int(r['sync_ns']) for r in sub)
        Hs = [int(r['total_ns']) - int(r['sync_ns']) for r in sub]
        res[k] = {
            'n': len(sub), 'T_s': T / 1e9, 'S_s': S / 1e9, 'H_s': sum(Hs) / 1e9,
            'H_med_ms': statistics.median(Hs) / 1e6 if Hs else None,
            'H_mean_ms': statistics.mean(Hs) / 1e6 if Hs else None,
            'T_med_ms': statistics.median([int(r['total_ns']) for r in sub]) / 1e6,
            'graph_calls': sum(int(r['graph_launch_calls']) for r in sub),
        }
    gaps = []
    gk = []
    for i in range(len(rows) - 1):
        gaps.append(int(rows[i + 1]['start_ns']) - int(rows[i]['end_ns']))
        gk.append(kind(rows[i]['scope']))
    res['gap'] = {
        'total_s': sum(gaps) / 1e9,
        'after_decode_s': sum(g for g, k in zip(gaps, gk) if k == 'decode') / 1e9,
        'after_prefill_s': sum(g for g, k in zip(gaps, gk) if k == 'prefill') / 1e9,
        'med_us': statistics.median(gaps) / 1e3 if gaps else None,
    }
    return res


def main():
    d = sys.argv[1]
    files = sorted(glob.glob(os.path.join(d, 'rank*_pid*.csv')))
    per = [one(f) for f in files]
    out = {'case_dir': d, 'ranks': len(per), 'per_rank': per}
    for k in ('decode', 'prefill'):
        vals = [p[k] for p in per if k in p]
        if vals:
            out[k + '_mean'] = {f: statistics.mean(v[f] for v in vals) for f in vals[0]}
    if per:
        out['gap_mean'] = {f: statistics.mean(p['gap'][f] for p in per) for f in per[0]['gap']}
    print(json.dumps(out, indent=1, ensure_ascii=False))


if __name__ == '__main__':
    sys.exit(main())
