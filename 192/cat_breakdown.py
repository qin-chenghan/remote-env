#!/usr/bin/env python3
"""窗口内 kernel 按类别聚合（精确值）。类别按 kernel 名归类，避免 comm/other 混淆。"""
import argparse, collections, json, os, sqlite3

MIN_GRAPH_MS = 5.0

def classify(n):
    nl = n.lower()
    if 'allreduce' in nl: return 'allreduce'
    if 'allgather' in nl: return 'allgather'
    if 'gemm' in nl or 'gemv' in nl: return 'gemm/gemv'
    if 'flash_attn' in nl or 'cached_kv_attention' in nl or 'attention' in nl: return 'attention'
    if 'rms_norm' in nl or 'norm' in nl: return 'norm'
    if 'quant' in nl: return 'quant'
    if 'elementwise' in nl: return 'elementwise'
    if 'copy' in nl: return 'copy(misc)'
    return 'other'

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('ptrace')
    ap.add_argument('--json', action='store_true')
    args = ap.parse_args()
    db = sqlite3.connect("file:%s?mode=ro" % args.ptrace, uri=True)
    case = os.path.basename(args.ptrace).split('.ixsys')[0]
    jp = os.path.join(os.path.dirname(os.path.abspath(args.ptrace)), case + '.json')
    bench = float(json.load(open(jp))['duration']) if os.path.exists(jp) else None
    dev = 0
    g = db.execute('select ts,dur,processId from cuda_graph_data where deviceId=?', (dev,)).fetchall()
    cand = [(t, d, p) for t, d, p in g if d >= MIN_GRAPH_MS * 1e6]
    pid = collections.Counter(p for _, _, p in cand).most_common(1)[0][0]
    main_g = sorted((t, d) for t, d, p in cand if p == pid)
    lo, hi = main_g[0][0], main_g[-1][0] + main_g[-1][1]
    start = max((hi - lo) - bench * 1e9, 0) if bench else 0
    wlo = int(lo + start)
    rows = db.execute(
        "select n.name, k.dur from cuda_kernel_data k join function_name_map n on n.id=k.name_id "
        "where k.deviceId=? and k.ts>=? and k.ts<?", (dev, wlo, hi)).fetchall()
    cat = collections.Counter(); cnt = collections.Counter()
    for n, d in rows:
        c = classify(n); cat[c] += d; cnt[c] += 1
    out = {'total_s': sum(cat.values()) / 1e9, 'n': len(rows),
           'cats': {k: {'s': v / 1e9, 'n': cnt[k]} for k, v in sorted(cat.items(), key=lambda kv: -kv[1])}}
    if args.json:
        print(json.dumps(out, indent=1))
    else:
        print(f"total {out['total_s']:.4f}s n={out['n']}")
        for k, v in out['cats'].items():
            print(f"  {k:16s} {v['s']:.4f}s  n={v['n']}")

if __name__ == '__main__':
    main()
