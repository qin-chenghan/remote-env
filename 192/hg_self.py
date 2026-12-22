#!/usr/bin/env python3
"""H-interval self-time attribution for a torch-profiler trace (streaming, stdlib).

H = execute_context scope on worker main thread minus union of sync calls inside.
For every X event on the main thread (python_function/cpu_op/cuda_runtime/cuda_driver),
compute its overlap with H intervals; self = overlap minus sum(children overlap).
Attribute self time to (a) the event key and (b) nearest enclosing .py frame (owner).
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
    if not iv:
        return []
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


def overlap(ts, end, h_iv, h_starts):
    i = bisect.bisect_right(h_starts, ts) - 1
    if i < 0: i = 0
    ov = 0.0
    while i < len(h_iv) and h_iv[i][0] < end:
        a = max(ts, h_iv[i][0]); b = min(end, h_iv[i][1])
        if b > a: ov += b - a
        i += 1
    return ov


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('trace')
    ap.add_argument('--top', type=int, default=25)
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
    tid = collections.Counter(t for n, t, ts, d in rt if n == b'cudaGraphLaunch').most_common(1)[0][0]
    syncs = [(ts, ts + d) for n, t, ts, d in rt if t == tid and n in SYNC]
    scopes = [(ts, ts + d) for t, ts, d in ua if t == tid]
    h_iv = build_h(scopes, syncs); h_starts = [s for s, _ in h_iv]
    T = sum(e - s for s, e in merge(scopes)) / 1e6
    S = sum(e - s for s, e in merge(syncs)) / 1e6
    H = sum(e - s for s, e in h_iv) / 1e6
    self_t = collections.Counter(); owner_t = collections.Counter()
    calls = collections.Counter()
    stack = []  # [end, key, ov, child_ov, owner]
    def finish(p):
        v = p[2] - p[3]
        if v > 0:
            self_t[p[1]] += v
            owner_t[p[4] or '(no .py frame)'] += v
    tail = b''
    with gzip.open(args.trace, 'rb') as g:
        while True:
            b = g.read(1 << 24)
            if not b: break
            buf = tail + b
            for m in RE_ANY.finditer(buf):
                if int(m.group(3)) != tid: continue
                cat = m.group(1).decode(); nm = m.group(2).decode('utf-8', 'replace')
                ts = float(m.group(4)); dur = float(m.group(5)); end = ts + dur
                while stack and ts >= stack[-1][0]:
                    finish(stack.pop())
                ov = overlap(ts, end, h_iv, h_starts)
                if ov <= 0:
                    # still push to keep nesting (children may overlap H)
                    stack.append([end, (cat, nm), 0.0, 0.0, stack[-1][4] if stack else None])
                    calls[(cat, nm)] += 1
                    continue
                if stack:
                    stack[-1][3] += ov
                parent_owner = stack[-1][4] if stack else None
                owner = parent_owner
                if cat == 'python_function' and '.py(' in nm:
                    owner = nm
                stack.append([end, (cat, nm), ov, 0.0, owner])
                calls[(cat, nm)] += 1
            tail = buf[-4096:]
    while stack: finish(stack.pop())
    out = {
        'trace': args.trace, 'main_tid': tid, 'scopes': len(scopes),
        'T_s': T, 'S_s': S, 'H_s': H,
        'self_top': [{'cat': k[0], 'name': k[1][:120], 's': v / 1e6, 'n': calls[k]}
                     for k, v in self_t.most_common(args.top)],
        'owner_top': [{'name': k[:120], 's': v / 1e6} for k, v in owner_t.most_common(args.top)],
        'self_by_cat': {c: sum(v for k, v in self_t.items() if k[0] == c) / 1e6
                        for c in ('python_function', 'cpu_op', 'cuda_runtime', 'cuda_driver')},
        'owner_all': {k: v / 1e6 for k, v in owner_t.most_common(60)},
    }
    print(json.dumps(out, indent=1, ensure_ascii=False))


if __name__ == '__main__':
    sys.exit(main())
