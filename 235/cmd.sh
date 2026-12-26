#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 235 的 torch trace 上统计 gpu_memcpy（HtoD/DtoH/DtoD）与 kernel，
#   与 32 同一脚本口径对比（32 侧已经算过：base 1024/1024 HtoD 0.030ms/步、
#   DtoD 0.200ms/步、DtoH 0.007ms/步、kernel 2.000ms/步）。
#   结果落小文件到 235/tmp/tp2torch/memcpy_*.json（每份几 KB），日志只打摘要。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

ROOT=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
DEST="$DIR/tmp/tp2torch"
mkdir -p "$DEST"

cat > /tmp/tp2_memcpy_scan.py <<'PY'
import gzip, re, sys, json, collections

ESC = rb'(?:[^"\\]|\\.)*'
RE_K = re.compile(rb'"ph": "X", "cat": "kernel", "name": "(' + ESC + rb')", "pid": \d+, "tid": \d+,\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')
RE_M = re.compile(rb'"ph": "X", "cat": "gpu_memcpy", "name": "(' + ESC + rb')", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')
RE_R = re.compile(rb'"ph": "X", "cat": "cuda_runtime", "name": "cudaGraphLaunch", "pid": \d+, "tid": (\d+),\s*\n\s*"ts": ([\d.]+), "dur": ([\d.]+),')

def scan(path):
    ks = []            # (ts, dur)
    ms = collections.defaultdict(lambda: [0, 0.0])   # (tid, name) -> [n, us]
    gl = []
    with gzip.open(path, 'rb') as g:
        tail = b''
        while True:
            b = g.read(1 << 24)
            if not b:
                break
            buf = tail + b
            for m in RE_K.finditer(buf):
                ks.append((float(m.group(2)), float(m.group(3))))
            for m in RE_M.finditer(buf):
                nm = m.group(1).decode('utf-8', 'replace')
                tid = int(m.group(2)); ts = float(m.group(3)); dur = float(m.group(4))
                a = ms[(tid, nm)]; a[0] += 1; a[1] += dur
            for m in RE_R.finditer(buf):
                gl.append((float(m.group(2)), float(m.group(3))))
            tail = buf[-4096:]
    return ks, ms, gl

def merged(iv):
    iv = sorted(iv); out = []
    for s, e in iv:
        if out and s <= out[-1][1]:
            if e > out[-1][1]: out[-1][1] = e
        else: out.append([s, e])
    return out

def main():
    path, steps, out_path = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    ks, ms, gl = scan(path)
    ksum = sum(d for _, d in ks)
    msum = sum(v[1] for v in ms.values())
    kbusy = sum(e - s for s, e in merged([(s, s + d) for s, d in ks]))
    m_iv = []
    for (tid, nm), (n, us) in ms.items():
        pass
    # need per-event intervals for union -> re-scan would be costly; approximate union via kernel+memcpy intervals
    # do a second lightweight pass is fine (streaming again)
    mem_iv = []
    with gzip.open(path, 'rb') as g:
        tail = b''
        while True:
            b = g.read(1 << 24)
            if not b: break
            buf = tail + b
            for m in RE_M.finditer(buf):
                ts = float(m.group(3)); dur = float(m.group(4))
                mem_iv.append((ts, ts + dur))
            tail = buf[-4096:]
    allbusy = merged([(s, s + d) for s, d in ks] + mem_iv)
    busy = sum(e - s for s, e in allbusy)
    mb = {}
    for (tid, nm), (n, us) in sorted(ms.items()):
        mb['dev%d %s' % (tid, nm)] = {'n': n, 'sum_s': us / 1e6, 'per_step_ms': us / 1e6 / steps * 1e3}
    res = {
        'trace': path, 'steps': steps,
        'kernels': {'n': len(ks), 'sum_s': ksum / 1e6, 'per_step_ms': ksum / 1e6 / steps * 1e3, 'union_s': kbusy / 1e6},
        'kernel_top_per_step_ms': {},
        'memcpy': mb,
        'memcpy_total_s': msum / 1e6,
        'union_kernel_memcpy_s': busy / 1e6,
        'union_per_step_ms': busy / 1e6 / steps * 1e3,
        'graph_launch_n': len(gl),
    }
    if gl:
        gl.sort()
        res['graph_launch_span_s'] = (gl[-1][0] - gl[0][0]) / 1e6
    with open(out_path, 'w') as f:
        json.dump(res, f, indent=1)
    print(json.dumps(res, ensure_ascii=False))

if __name__ == '__main__':
    main()
PY

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 trace gpu_memcpy / kernel 预算（同 32 口径）"
  echo

  echo "===== 0. trace 文件 ====="
  ls -la "$ROOT"/*/bs8_*/trace/rank0.*.pt.trace.json.gz 2>&1 | head -8
  echo

  echo "===== 1. 扫描（rank0，逐 case） ====="
  for d in "$ROOT"/tp2-torch-*; do
    [ -d "$d" ] || continue
    tag=$(basename "$d"); tag="${tag#tp2-torch_}"
    for c in "$d"/bs8_*; do
      [ -d "$c" ] || continue
      case_id=$(basename "$c")
      r0=$(ls "$c"/trace/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
      [ -n "$r0" ] || { echo "SKIP $tag $case_id (no trace)"; continue; }
      steps=$(python3 -c "
import sys
c='$case_id'
print({'bs8_in1024_out1024':13249,'bs8_in1_out2048':26649,'bs8_in2048_out1':1}[c])
")
      out="$DEST/memcpy_${tag}_${case_id}.json"
      echo "-- $tag $case_id --"
      timeout 900 python3 /tmp/tp2_memcpy_scan.py "$r0" "$steps" "$out" > /tmp/memcpy_one.log 2>&1 \
        && python3 - "$out" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print('  steps=%d kernels n=%d sum=%.3fs per_step=%.3fms union=%.3fs'%(
  d['steps'], d['kernels']['n'], d['kernels']['sum_s'], d['kernels']['per_step_ms'], d['kernels']['union_s']))
for k,v in d['memcpy'].items():
    print('  %-34s n=%6d sum=%.3fs per_step=%.4fms'%(k, v['n'], v['sum_s'], v['per_step_ms']))
print('  memcpy_total=%.3fs union_k+m=%.3fs per_step=%.3fms graph_launch=%d'%(
  d['memcpy_total_s'], d['union_kernel_memcpy_s'], d['union_per_step_ms'], d['graph_launch_n']))
PY
      echo
    done
  done
  echo "### 完成：235 trace memcpy 预算"
} 2>&1 | tee "$OUT"
