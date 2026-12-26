#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。导出 235 TP2 base/opt litehost 逐 scope CSV 的 decode/prefill 拆分
#   （同 32 的 lh_split.py 口径），并与 920B 对照看 S 增量落在 decode 还是 prefill。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf/vllmBench-tp2
B=$P/tp2-base_20261225_162654
O=$P/tp2-opt_20261225_162654

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 TP2 litehost decode/prefill 拆分（lh_split 同口径）"
  echo

  for tag in "base:$B" "opt:$O"; do
    name="${tag%%:*}"; d="${tag#*:}"
    echo "===== $name ($d) ====="
    docker exec "$CT" bash -lc "ls -la $d/litehost 2>/dev/null | head -12" 2>&1
    echo "-- cases --"
    docker exec "$CT" bash -lc "ls -d $d/litehost/bs8_* 2>/dev/null | xargs -r -n1 basename" 2>&1
    echo "-- 逐 case 拆分（两份 rank 均值）--"
    docker exec -i "$CT" python3 - "$d/litehost" <<'PY' 2>&1
import csv, glob, json, os, re, statistics, sys
root = sys.argv[1]
SCOPE = re.compile(r'execute_context_(\d+)\((\d+)\)_generation_(\d+)\((\d+)\)')
def kind(scope):
    m = SCOPE.match(scope)
    if not m: return 'other'
    return 'prefill' if int(m.group(1)) > 0 else 'decode'
def one(path):
    rows = list(csv.DictReader(open(path)))
    out = {}
    for r in rows:
        out.setdefault(kind(r['scope']), []).append(r)
    res = {}
    for k, sub in out.items():
        T = [int(r['total_ns']) for r in sub]
        S = [int(r['sync_ns']) for r in sub]
        H = [t - s for t, s in zip(T, S)]
        sst = sum(int(r.get('stream_sync_ns') or 0) for r in sub)
        sev = sum(int(r.get('event_sync_ns') or 0) for r in sub)
        res[k] = dict(n=len(sub), T_tot=sum(T)/1e9, S_tot=sum(S)/1e9, H_tot=sum(H)/1e9,
                      T_med_ms=statistics.median(T)/1e6, S_med_ms=statistics.median(S)/1e6,
                      H_med_ms=statistics.median(H)/1e6,
                      stream_sync_s=sst/1e9, event_sync_s=sev/1e9,
                      graph_calls=sum(int(r.get('graph_launch_calls') or 0) for r in sub))
    gaps = [int(rows[i+1]['start_ns']) - int(rows[i]['end_ns']) for i in range(len(rows)-1)]
    res['gap'] = dict(total_s=sum(gaps)/1e9, med_us=statistics.median(gaps)/1e3)
    return res
cases = sorted(os.path.basename(p) for p in glob.glob(os.path.join(root, 'bs8_*')))
for c in cases:
    files = sorted(glob.glob(os.path.join(root, c, 'rank*_pid*.csv')))
    if not files:
        print('CASE', c, 'no csv'); continue
    per = [one(f) for f in files]
    def mean(fn):
        vals = [fn(x) for x in per if x.get(fn.__name__) is not None]
        return sum(vals)/len(vals) if vals else None
    def g(d, *keys):
        x = d
        for k in keys: x = x.get(k, {}) if isinstance(x, dict) else None
        return x
    for kind_ in ('decode', 'prefill'):
        if kind_ not in per[0]: continue
        n = mean(lambda x, k=kind_: x[k]['n'])
        T = mean(lambda x, k=kind_: x[k]['T_tot'])
        S = mean(lambda x, k=kind_: x[k]['S_tot'])
        H = mean(lambda x, k=kind_: x[k]['H_tot'])
        Tm = mean(lambda x, k=kind_: x[k]['T_med_ms'])
        Sm = mean(lambda x, k=kind_: x[k]['S_med_ms'])
        Hm = mean(lambda x, k=kind_: x[k]['H_med_ms'])
        ss = mean(lambda x, k=kind_: x[k]['stream_sync_s'])
        se = mean(lambda x, k=kind_: x[k]['event_sync_s'])
        print('CASE %s %s n=%.0f Ttot=%.3f Stot=%.3f Htot=%.3f Tmed=%.3f Smed=%.3f Hmed=%.3f stream=%.3f event=%.3f' % (
            c, kind_, n or 0, T or 0, S or 0, H or 0, Tm or 0, Sm or 0, Hm or 0, ss or 0, se or 0))
    gt = mean(lambda x: x['gap']['total_s'])
    gm = mean(lambda x: x['gap']['med_us'])
    print('CASE %s gap_tot=%.3f gap_med_us=%.1f' % (c, gt or 0, gm or 0))
PY
    echo
  done
  echo "### 完成：235 TP2 litehost decode/prefill 拆分"
} 2>&1 | tee "$OUT"
