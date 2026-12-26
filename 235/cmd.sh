#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。kernel 与 memcpy 都已对齐（差值 <0.1%），剩下的 +0.48 ms/步在
#   设备侧非 kernel/非 memcpy 时间：查 decod step 内的图内节点间隙（相邻 kernel/memcpy
#   边界之间的空隙）与 graph_launch 内的时间去哪了。
#   结果落 235/tmp/tp2torch/gap_*.json（小文件），日志打摘要。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

ROOT=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
DEST="$DIR/tmp/tp2torch"
mkdir -p "$DEST"

cat > /tmp/tp2_devgap_scan.py <<'PY'
import gzip, re, sys, json, collections, bisect

ESC = rb'(?:[^"\\]|\\.)*'
RE_K = re.compile(rb'"ph": "X", "cat": "kernel", "name": "(' + ESC + rb')", "pid": \d+, "tid": \d+,\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')
RE_M = re.compile(rb'"ph": "X", "cat": "gpu_memcpy", "name": "(' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')
RE_GL = re.compile(rb'"ph": "X", "cat": "cuda_runtime", "name": "cudaGraphLaunch", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')

def merged(iv):
    iv = sorted(iv); out = []
    for s, e in iv:
        if out and s <= out[-1][1]:
            if e > out[-1][1]: out[-1][1] = e
        else: out.append([s, e])
    return out

def main():
    path, steps, out_path = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    ks = []; ms = []
    gl = []
    with gzip.open(path, 'rb') as g:
        tail = b''
        while True:
            b = g.read(1 << 24)
            if not b: break
            buf = tail + b
            for m in RE_K.finditer(buf):
                ks.append((float(m.group(2)), float(m.group(3))))
            for m in RE_M.finditer(buf):
                ms.append((float(m.group(3)), float(m.group(4))))
            for m in RE_GL.finditer(buf):
                gl.append((float(m.group(2)), float(m.group(3)), int(m.group(1))))
            tail = buf[-4096:]
    busy = merged([(s, s + d) for s, d in ks] + [(s, s + d) for s, d in ms])
    # gaps between adjacent busy intervals
    gaps = []
    for i in range(len(busy) - 1):
        g = busy[i + 1][0] - busy[i][1]
        if g > 0: gaps.append(g)
    gaps.sort()
    tot_gap = sum(gaps) / 1e6
    # gap histogram by size
    bins = [(0, 1e3), (1e3, 5e3), (5e3, 20e3), (20e3, 100e3), (100e3, 1e6), (1e6, 1e12)]
    hist = []
    for lo, hi in bins:
        sel = [x for x in gaps if lo <= x < hi]
        hist.append({'lo_us': lo / 1e3, 'hi_us': (hi / 1e3 if hi < 1e12 else None),
                     'n': len(sel), 'sum_s': sum(sel) / 1e6})
    # per graph-launch: main tid = most common tid among GL
    tids = collections.Counter(t for _, _, t in gl)
    tid = tids.most_common(1)[0][0] if tids else None
    gl_main = sorted(ts for ts, dur, t in gl if t == tid)
    span = (gl_main[-1] - gl_main[0]) / 1e6 if len(gl_main) > 1 else 0.0
    # busy inside [first_gl, last_gl] for main tid
    if gl_main:
        lo, hi = gl_main[0], gl_main[-1]
        inside = 0.0
        for s, e in busy:
            a = max(s, lo); b = min(e, hi)
            if b > a: inside += (b - a)
        outside = (hi - lo) - inside
    else:
        inside = outside = 0.0
    res = {
        'trace': path, 'steps': steps,
        'span_gl_s': span,
        'busy_union_s': sum(e - s for s, e in busy) / 1e6,
        'busy_in_span_s': inside / 1e6,
        'nonbusy_in_span_s': outside / 1e6,
        'nonbusy_per_step_ms': outside / 1e6 / steps * 1e3 if steps else None,
        'gap_n': len(gaps),
        'gap_total_s': tot_gap,
        'gap_per_step_ms': tot_gap / steps * 1e3 if steps else None,
        'gap_median_us': gaps[len(gaps) // 2] / 1e3 if gaps else None,
        'gap_p90_us': gaps[int(len(gaps) * 0.9)] / 1e3 if len(gaps) > 10 else None,
        'gap_hist': hist,
        'gl_n': len(gl_main),
    }
    with open(out_path, 'w') as f:
        json.dump(res, f, indent=1)
    print(json.dumps(res, ensure_ascii=False))

if __name__ == '__main__':
    main()
PY

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 trace 设备侧非 busy 时间 / 间隙（同 32 口径）"
  echo

  echo "===== 1. 扫描 rank0（base/opt × 3 case，仅 1024/1024 与 1/2048） ====="
  for d in "$ROOT"/tp2-torch-*; do
    [ -d "$d" ] || continue
    tag=$(basename "$d"); tag="${tag#tp2-torch_}"
    for c in "$d"/bs8_in1024_out1024 "$d"/bs8_in1_out2048; do
      [ -d "$c" ] || continue
      case_id=$(basename "$c")
      r0=$(ls "$c"/trace/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
      [ -n "$r0" ] || { echo "SKIP $tag $case_id"; continue; }
      steps=$(python3 -c "print(13249 if '$case_id'=='bs8_in1024_out1024' else 26649)")
      out="$DEST/gap_${tag}_${case_id}.json"
      echo "-- $tag $case_id --"
      timeout 900 python3 /tmp/tp2_devgap_scan.py "$r0" "$steps" "$out" > /tmp/gap_one.log 2>&1 || { tail -3 /tmp/gap_one.log; continue; }
      python3 - "$out" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print('  span=%.1fs busy_union=%.3fs in_span=%.3fs nonbusy=%.3fs (%.3f ms/step)'%(
  d['span_gl_s'], d['busy_union_s'], d['busy_in_span_s'], d['nonbusy_in_span_s'], d['nonbusy_per_step_ms'] or 0))
print('  gaps n=%d total=%.3fs (%.3f ms/step) median=%.1fus p90=%.1fus gl_n=%d'%(
  d['gap_n'], d['gap_total_s'], d['gap_per_step_ms'] or 0, d['gap_median_us'] or 0, d['gap_p90_us'] or 0, d['gl_n']))
for h in d['gap_hist']:
    if h['n']: print('    gap %s-%s us: n=%d sum=%.3fs'%(h['lo_us'], h['hi_us'], h['n'], h['sum_s']))
PY
      echo
    done
  done
  echo "### 完成：235 trace 间隙预算"
} 2>&1 | tee "$OUT"
