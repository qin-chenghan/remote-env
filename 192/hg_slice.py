#!/usr/bin/env python3
"""Slice H (CPU time inside execute_model scopes, excluding CUDA sync wait) of a
torch-profiler trace, streaming (stdlib only, regex over decompressed bytes).

Definitions match litehost: T = execute_context scope duration on the worker main
thread; S = union of cudaStreamSynchronize/cudaEventSynchronize (and other
synchronizing runtime calls) inside the scope; H = T - S.

Outputs JSON with, for events on the main thread overlapping H intervals:
  - per category inclusive overlap seconds and event counts
  - top names per category by inclusive overlap seconds
  - total H seconds, scope count, sync-wait seconds (S)
"""
import argparse, collections, gzip, json, re, sys

ESC = rb'(?:[^"\\]|\\.)*'
RE_RT = re.compile(rb'"ph": "X", "cat": "cuda_runtime", "name": "(' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_UA = re.compile(rb'"ph": "X", "cat": "user_annotation", "name": "(execute_context' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_ANY = re.compile(
    rb'"ph": "X", "cat": "(python_function|cpu_op|cuda_runtime|cuda_driver)", "name": "(' + ESC + rb')", '
    rb'"pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
SYNC_NAMES = {b'cudaStreamSynchronize', b'cudaEventSynchronize', b'cudaDeviceSynchronize'}


def scan_runtime(path, chunk=1 << 24):
    rt = []   # (name, tid, ts, dur)
    ua = []   # (name, tid, ts, dur)
    tail = b''
    with gzip.open(path, 'rb') as g:
        while True:
            b = g.read(chunk)
            if not b:
                break
            buf = tail + b
            for m in RE_RT.finditer(buf):
                rt.append((m.group(1), int(m.group(2)), float(m.group(3)), float(m.group(4))))
            for m in RE_UA.finditer(buf):
                ua.append((m.group(1).decode('utf-8', 'replace'), int(m.group(2)), float(m.group(3)), float(m.group(4))))
            tail = buf[-4096:]
    return rt, ua


def merge(iv):
    if not iv:
        return []
    iv = sorted(iv)
    out = [list(iv[0])]
    for s, e in iv[1:]:
        if s <= out[-1][1]:
            if e > out[-1][1]:
                out[-1][1] = e
        else:
            out.append([s, e])
    return [(s, e) for s, e in out]


def build_h_intervals(scopes, syncs):
    """scopes: [(s,e)], syncs: [(s,e)] -> H intervals (scope minus sync union)."""
    syncs = merge(syncs)
    h = []
    j = 0
    for s, e in sorted(scopes):
        cur = s
        while j < len(syncs) and syncs[j][1] <= s:
            j += 1
        k = j
        while k < len(syncs) and syncs[k][0] < e:
            ss, se = syncs[k]
            if ss > cur:
                h.append((cur, min(ss, e)))
            cur = max(cur, se)
            if cur >= e:
                break
            k += 1
        if cur < e:
            h.append((cur, e))
    return merge(h)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('trace')
    ap.add_argument('--top', type=int, default=15)
    args = ap.parse_args()
    rt, ua = scan_runtime(args.trace)
    tid = collections.Counter(t for n, t, ts, d in rt if n == b'cudaGraphLaunch').most_common(1)[0][0]
    main_syncs = [(ts, ts + d) for n, t, ts, d in rt if t == tid and n in SYNC_NAMES]
    scopes = [(ts, ts + d) for nm, t, ts, d in ua if t == tid]
    h_iv = build_h_intervals(scopes, main_syncs)
    h_starts = [s for s, _ in h_iv]
    h_total = sum(e - s for s, e in h_iv) / 1e6
    s_total = sum(e - s for s, e in merge(main_syncs)) / 1e6
    t_total = sum(e - s for s, e in merge(scopes)) / 1e6
    # stream pass 2 over all needed categories
    import bisect
    cat_s = collections.Counter(); cat_n = collections.Counter()
    name_s = collections.defaultdict(collections.Counter)
    name_n = collections.defaultdict(collections.Counter)
    tail = b''
    with gzip.open(args.trace, 'rb') as g:
        while True:
            b = g.read(1 << 24)
            if not b:
                break
            buf = tail + b
            for m in RE_ANY.finditer(buf):
                if int(m.group(3)) != tid:
                    continue
                cat = m.group(1).decode()
                nm = m.group(2).decode('utf-8', 'replace')
                ts = float(m.group(4)); dur = float(m.group(5))
                e = ts + dur
                # overlap with H intervals
                i = bisect.bisect_right(h_starts, ts) - 1
                if i < 0:
                    i = 0
                ov = 0.0
                while i < len(h_iv) and h_iv[i][0] < e:
                    a = max(ts, h_iv[i][0]); b2 = min(e, h_iv[i][1])
                    if b2 > a:
                        ov += b2 - a
                    i += 1
                if ov <= 0:
                    continue
                cat_s[cat] += ov; cat_n[cat] += 1
                name_s[cat][nm] += ov; name_n[cat][nm] += 1
            tail = buf[-4096:]
    out = {
        'trace': args.trace,
        'main_tid': tid,
        'scopes': len(scopes),
        'T_s': t_total,
        'S_s': s_total,
        'H_s': h_total,
        'h_intervals': len(h_iv),
        'cat': {c: {'s': cat_s[c] / 1e6, 'n': cat_n[c]} for c in cat_s},
        'top': {c: [{'name': n, 's': v / 1e6, 'n': name_n[c][n]} for n, v in name_s[c].most_common(args.top)]
                for c in name_s},
    }
    print(json.dumps(out, indent=1, ensure_ascii=False))


if __name__ == '__main__':
    sys.exit(main())
