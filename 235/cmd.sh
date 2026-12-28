#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。S 内部结构对比（1024/1024，串行 serial-opt/base 与 32 对比）：
#   1) litehost 逐 step CSV：sync_ns 的分布 + stream_sync/event_sync + sync_calls +
#      thread_cpu_ns，与 32 的 CSV 同口径；同时跑出 32 的口径数字供比对；
#   2) torch trace：decode scope 内 pre-sync / sync / post-sync 的拆分（median/mean）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
ROOT=$P/vllmBench-tp2-final

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：S 内部结构对比（litehost CSV + torch trace scope 拆分）"
  echo

  echo "===== 1. litehost 逐 step CSV：S 的构成（serial-opt / serial-base） ====="
  docker exec -i "$CT" python3 - "$P/vllmBench-tp2" <<'PY' 2>&1
import csv, glob, os, sys
root = sys.argv[1]
def one(d, label):
    if not os.path.isdir(d):
        print('%-30s 无目录' % label); return
    for f in sorted(glob.glob(os.path.join(d, 'litehost', 'bs8_in1024_out1024', 'rank*_pid*.csv'))):
        rows = [r for r in csv.DictReader(open(f))
                if r['scope'].startswith('execute_context_0') and r['phase'] == 'formal_work']
        n = len(rows)
        if not n: continue
        def m(k): return sum(int(r[k] or 0) for r in rows) / n / 1e6
        S = sorted(int(r['sync_ns'] or 0) for r in rows)
        def pc(p): return S[int(n * p)] / 1e6
        print('%-22s %s n=%d T=%.3f S=%.3f H=%.3f S_p10=%.3f p50=%.3f p90=%.3f p99=%.3f | stream=%.3f event=%.3f other=%.3f | stream_calls=%.2f graph=%.2f' % (
            label, f.split('/')[-1][:6], n, m('total_ns'), m('sync_ns'), m('total_ns') - m('sync_ns'),
            pc(0.1), pc(0.5), pc(0.9), pc(0.99),
            m('stream_sync_ns'), m('event_sync_ns'), m('other_sync_ns'),
            sum(int(r['stream_sync_calls'] or 0) for r in rows) / n,
            sum(int(r['graph_launch_calls'] or 0) for r in rows) / n))
def latest(pat):
    ds = sorted(glob.glob(os.path.join(root, pat)))
    return ds[-1] if ds else None
for pat, lab in [('serial-opt_1024_*', '235 serial-opt'), ('serial-base_1024_*', '235 serial-base'),
                 ('tp2-opt_20261225_162654', '235 par-opt 12-25'), ('tp2-base_20261225_162654', '235 par-base 12-25')]:
    d = latest(pat)
    if d: one(d, lab)
PY
  echo

  echo "===== 2. torch trace：decode scope 内 pre-sync / sync / post-sync（235 串行 trace） ====="
  docker exec -i "$CT" python3 - "$ROOT" <<'PY' 2>&1
import gzip, re, sys, glob, os, collections, statistics
ROOT = sys.argv[1]
ESC = rb'(?:[^"\\]|\\.)*'
RE_R = re.compile(rb'"ph": "X", "cat": "cuda_runtime", "name": "(' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')
RE_U = re.compile(rb'"ph": "X", "cat": "user_annotation", "name": "(execute_context[^"]*)", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')
def one(tag, trace_dir):
    files = sorted(glob.glob(os.path.join(trace_dir, 'rank0.*.pt.trace.json.gz')))
    if not files:
        print(tag, 'no trace'); return
    p = files[0]
    rt = []; ua = []
    with gzip.open(p, 'rb') as g:
        tail = b''
        while True:
            b = g.read(1 << 24)
            if not b: break
            buf = tail + b
            for m in RE_R.finditer(buf):
                rt.append((float(m.group(3)), float(m.group(4)), m.group(1).decode(), int(m.group(2))))
            for m in RE_U.finditer(buf):
                ua.append((float(m.group(3)), float(m.group(4)), m.group(1).decode(), int(m.group(2))))
            tail = buf[-4096:]
    gl = [x for x in rt if x[2] == 'cudaGraphLaunch']
    if not gl:
        print(tag, 'no graph launch'); return
    tid = collections.Counter(x[3] for x in gl).most_common(1)[0][0]
    syncs = sorted([x for x in rt if x[3] == tid and x[2] == 'cudaStreamSynchronize'], key=lambda x: x[0])
    scopes = sorted([x for x in ua if x[3] == tid and 'execute_context_0' in x[2]], key=lambda x: x[0])
    pre = []; syn = []; post = []; dur = []
    si = 0
    for i, (st, du, name, _) in enumerate(scopes):
        while si < len(syncs) and syncs[si][0] < st: si += 1
        j = si; found = None
        while j < len(syncs) and syncs[j][0] <= st + du:
            if syncs[j][0] >= st: found = syncs[j]; break
            j += 1
        if found is None: continue
        pre.append((found[0] - st) / 1e3); syn.append(found[1] / 1e3); post.append((st + du - (found[0] + found[1])) / 1e3); dur.append(du / 1e3)
    if not pre:
        print(tag, 'no sync in decode scope'); return
    med = lambda v: statistics.median(v)
    print('%-22s n=%d median: scope_dur=%.3f pre_sync=%.3f sync=%.3f post_sync=%.3f | mean: pre=%.3f sync=%.3f post=%.3f' % (
        tag, len(pre), med(dur), med(pre), med(syn), med(post), sum(pre)/len(pre), sum(syn)/len(syn), sum(post)/len(post)))
for pat, lab in [('tp2-torch-opt_20261226_125416', '235 torch-opt'), ('tp2-torch-base_20261226_114849', '235 torch-base')]:
    ds = sorted(glob.glob(os.path.join(ROOT, pat, 'bs8_in1024_out1024', 'trace')))
    if ds: one(lab, ds[0])
PY
  echo
  echo "### 完成：S 内部结构对比"
} 2>&1 | tee "$OUT"
