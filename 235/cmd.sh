#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。排查 235 litehost CSV 结构（上次解析全 0）：
#   列目录 + 文件头 + 列名，确认文件命名与表头后重算 decode/prefill 拆分。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
B=/home/qch/scripts/litehost_perf/vllmBench-tp2/tp2-base_20261225_162654
O=/home/qch/scripts/litehost_perf/vllmBench-tp2/tp2-opt_20261225_162654

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 litehost CSV 结构排查 + 拆分重算"
  echo

  echo "===== 1. base litehost 目录树（前 3 层）====="
  docker exec "$CT" bash -lc "find $B/litehost -maxdepth 3 -printf '%y %10s %p\n' 2>/dev/null | head -60" 2>&1
  echo

  echo "===== 2. 一个 case 里的文件 ====="
  docker exec "$CT" bash -lc "ls -la $B/litehost/bs8_in1024_out1024/ 2>&1 | head -20; find $B/litehost/bs8_in1024_out1024 -type f | head -20" 2>&1
  echo

  echo "===== 3. 找所有 csv 及其表头 ====="
  docker exec "$CT" bash -lc "find $B/litehost -name '*.csv' | head -10; echo '-- head --'; f=\$(find $B/litehost -name '*.csv' | head -1); echo \"file=\$f\"; [ -n \"\$f\" ] && head -3 \"\$f\"" 2>&1
  echo

  echo "===== 4. host_report 结构 ====="
  docker exec "$CT" bash -lc "ls -la $B/host_summary/ 2>/dev/null; ls -la $B/litehost/bs8_in1024_out1024/host_report 2>/dev/null | head; cat $B/litehost/bs8_in1024_out1024/window.json 2>/dev/null | head -20" 2>&1
  echo

  echo "===== 5. 拆分重算（用 lh_split 同款逻辑，先探列名）====="
  docker exec -i "$CT" python3 - "$B/litehost" "$O/litehost" <<'PY' 2>&1
import csv, glob, json, os, re, statistics, sys

def find_csvs(root):
    return sorted(glob.glob(os.path.join(root, '**', '*.csv'), recursive=True))

for root in sys.argv[1:]:
    files = find_csvs(root)
    print('ROOT', root, 'csv_files', len(files))
    if not files:
        continue
    with open(files[0]) as f:
        rd = csv.reader(f)
        hdr = next(rd)
        row = next(rd, None)
    print(' first:', os.path.relpath(files[0], root))
    print(' header:', hdr)
    print(' row:', row)

    SCOPE = re.compile(r'execute_context_(\d+)\((\d+)\)_generation_(\d+)\((\d+)\)')
    def kind(s):
        m = SCOPE.match(s or '')
        if not m: return 'other'
        return 'prefill' if int(m.group(1)) > 0 else 'decode'

    def num(row, *names):
        for n in names:
            if n in row and row[n] not in (None, ''):
                try: return float(row[n])
                except Exception: pass
        return None

    cases = {}
    for p in files:
        rel = os.path.relpath(p, root)
        case = rel.split(os.sep)[0]
        if not case.startswith('bs8_'): continue
        cases.setdefault(case, []).append(p)

    for case in sorted(cases):
        agg = {}
        for p in cases[case]:
            rows = list(csv.DictReader(open(p)))
            for r in rows:
                k = kind(r.get('scope') or r.get('Scope') or '')
                T = num(r, 'total_ns', 'total_ns_sum')
                S = num(r, 'sync_ns')
                if T is None: continue
                a = agg.setdefault(k, {'n':0,'T':0.0,'S':0.0})
                a['n'] += 1; a['T'] += T/1e9; a['S'] += (S or 0)/1e9
        parts = []
        for k in ('decode','prefill'):
            a = agg.get(k)
            if a: parts.append('%s n=%d T=%.3f S=%.3f H=%.3f' % (k, a['n'], a['T'], a['S'], a['T']-a['S']))
        print('CASE', case, '|', ' ; '.join(parts))
PY
  echo

  echo "=== 完成：235 litehost CSV 结构排查 ==="
} 2>&1 | tee "$OUT"
