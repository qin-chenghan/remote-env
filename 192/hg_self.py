#!/usr/bin/env python3
"""H-interval self-time attribution for a torch-profiler trace (streaming, stdlib+numpy optional).

Trace events are grouped by category in the file (not time-ordered), so after a
first streaming pass to build H intervals (scope minus sync union), we collect
main-thread events that overlap any H interval, sort them by (ts, -dur), and run
a nesting stack to get self time + nearest-.py-frame owner.
"""
import argparse, bisect, collections, gzip, json, re, sys

ESC = rb'(?:[^"\\]|\\.)*'
RE_RT = re.compile(rb'"ph": "X", "cat": "cuda_runtime", "name": "(' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_UA = re.compile(rb'"ph": "X", "cat": "user_annotation", "name": "(execute_context' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
RE_ANY = re.compile(
    rb'"ph": "X", "cat": "(python_function|cpu_op|cuda_runtime|cuda_driver)", "name": "(' + ESC + rb')", '
    rb'"pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),', re.S)
SYNC = {b'cudaStreamSynchronize', b'cudaEventSynchronize', b'cudaDeviceSynchronize'}


def merge(iv):
    if not iv: return []
    iv = sorted(iv); out = [list(iv[0])]
    for s, e in iv[1:]:
        if s <= out[-1][1]:
            if e > out[-1][1]: out[-1][1] = e
        else: out.append([s, e])
    return [(s, e) for s, e in out]


def build_h(scopes, syncs):
    syncs = merge(syncs); h = []; j = 0
    for s, e in sorted(scopes):
        cur = s
        while j < len(syncs) and syncs[j][1] <= s: j += 1
        k = j
        while k < len(syncs) and syncs[k][0] < e:
            ss, se = syncs[k]
            if ss > cur: h.append((cur, min(ss, e)))
            cur = max(cur, se)
            if cur >= e: break
            k += 1
        if cur < e: h.append((cur, e))
    return merge(h)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('trace')
    ap.add_argument('--top', type=int, default=30)
    args = ap.parse_args()

    rt = []; ua = []; tail = b''
    with gzip.open(args.trace, 'rb') as g:
        while True:
            b = g.read(1 << 24)
            if not b: break
            buf = tail + b
            for m in RE_RT.finditer(buf):
                rt.append((m.group(1), int(m.group(2)), float(m.group(3)), float(m.group(4))))
            for m in RE_UA.finditer(buf):
                ua.append((int(m.group(2)), float(m.group(3)), float(m.group(4))))
            tail = buf[-4096:]
    # main tid: prefer cudaGraphLaunch, else execute_context annotation tid
    gl = collections.Counter(t for n, t, ts, d in rt if n == b'cudaGraphLaunch')
    if gl:
        tid = gl.most_common(1)[0][0]
    else:
        tid = collections.Counter(t for t, ts, d in ua).most_common(1)[0][0]
    syncs = [(ts, ts + d) for n, t, ts, d in rt if t == tid and n in SYNC]
    scopes = [(ts, ts + d) for t, ts, d in ua if t == tid]
    h_iv = build_h(scopes, syncs); h_starts = [s for s, _ in h_iv]
    T = sum(e - s for s, e in merge(scopes)) / 1e6
    S = sum(e - s for s, e in merge(syncs)) / 1e6
    H = sum(e - s for s, e in h_iv) / 1e6
    if not h_iv:
        print(json.dumps({'trace': args.trace, 'error': 'no H intervals (no scopes/syncs)'}))
        return

    # pass 2: collect main-tid events overlapping H
    cats = {}; names = []
    name_id = {}
    ev = []  # (ts, dur, cat_id, name_id, ov)
    tail = b''
    with gzip.open(args.trace, 'rb') as g:
        while True:
            b = g.read(1 << 24)
            if not b: break
            buf = tail + b
            for m in RE_ANY.finditer(buf):
                if int(m.group(3)) != tid: continue
                ts = float(m.group(4)); dur = float(m.group(5)); e = ts + dur
                i = bisect.bisect_right(h_starts, ts) - 1
                if i < 0: i = 0
                ov = 0.0
                j = i
                while j < len(h_iv) and h_iv[j][0] < e:
                    a = max(ts, h_iv[j][0]); b2 = min(e, h_iv[j][1])
                    if b2 > a: ov += b2 - a
                    j += 1
                if ov <= 0: continue
                c = m.group(1).decode()
                nm = m.group(2).decode('utf-8', 'replace')
                nid = name_id.get(nm)
                if nid is None:
                    nid = len(names); name_id[nm] = nid; names.append(nm)
                ev.append((ts, dur, c, nid, ov))
            tail = buf[-4096:]

    # sort by ts asc, dur desc (parent before child)
    ev.sort(key=lambda x: (x[0], -x[1]))
    self_t = collections.Counter()   # (cat, name) -> us
    owner_t = collections.Counter()  # owner name -> us
    calls = collections.Counter()
    stack = []  # [end, cat, nid, ov, child_ov, owner]
    for ts, dur, c, nid, ov in ev:
        end = ts + dur
        while stack and ts >= stack[-1][0]:
            p = stack.pop()
            v = p[3] - p[4]
            if v > 0:
                self_t[(p[1], names[p[2]])] += v
                owner_t[p[5] or '(no .py frame)'] += v
        if stack:
            stack[-1][4] += ov
        parent_owner = stack[-1][5] if stack else None
        owner = parent_owner
        if c == 'python_function' and '.py(' in names[nid]:
            owner = names[nid]
        stack.append([end, c, nid, ov, 0.0, owner])
        calls[(c, names[nid])] += 1
    while stack:
        p = stack.pop()
        v = p[3] - p[4]
        if v > 0:
            self_t[(p[1], names[p[2]])] += v
            owner_t[p[5] or '(no .py frame)'] += v

    out = {
        'trace': args.trace, 'main_tid': tid, 'scopes': len(scopes),
        'T_s': T, 'S_s': S, 'H_s': H,
        'events_in_H': len(ev),
        'self_top': [{'cat': k[0], 'name': k[1][:120], 's': v / 1e6, 'n': calls[k]}
                     for k, v in self_t.most_common(args.top)],
        'owner_top': [{'name': k[:120], 's': v / 1e6} for k, v in owner_t.most_common(args.top)],
        'owner_all': {k[:120]: v / 1e6 for k, v in owner_t.most_common(80)},
        'self_by_cat': {c: sum(v for k, v in self_t.items() if k[0] == c) / 1e6
                        for c in ('python_function', 'cpu_op', 'cuda_runtime', 'cuda_driver')},
    }
    print(json.dumps(out, indent=1, ensure_ascii=False))


if __name__ == '__main__':
    sys.exit(main())
