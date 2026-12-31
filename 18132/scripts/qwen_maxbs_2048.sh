#!/usr/bin/env bash
# 18132: Qwen 2048/2048 最大并发（复用 qwen_maxbs_128.sh，OUTDIR/IN_LEN/OUT_LEN 环境变量覆盖）
#   + 吞吐扫描（在 max bs 的若干分档找吞吐峰值）。
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTDIR="${OUTDIR:-/home/qch/qwen_maxbs_2048}"
IN_LEN=2048 OUT_LEN=2048 PROBE_SEQS="${PROBE_SEQS:-200}" OUTDIR="$OUTDIR" \
  bash "$HERE/qwen_maxbs_128.sh"
echo "=== maxbs 完成；现在测 2048/2048 吞吐 ==="
MAXBS=$(python3 - <<'PY'
import json,glob
try:
    import os
    f='/home/qch/qwen_maxbs_2048/results/final.json'
    if not os.path.exists(f):
        files=sorted(glob.glob('/home/qch/qwen_maxbs_2048/results/*.json'), key=os.path.getmtime)
        f=files[-1]
    d=json.load(open(f))
    print(int(d.get('max_concurrency') or d.get('max_num_seqs') or 87))
except Exception:
    print(87)
PY
)
echo "MAXBS=$MAXBS"
CONC_LIST=$(python3 -c "
m=int('$MAXBS')
vals=sorted(set([max(8,m//8), max(8,m//4), max(8,m//2), int(m*0.75), m]))
print(' '.join(str(v) for v in vals))")
echo "CONC_LIST=$CONC_LIST"
MAXBS="$MAXBS" IN_LEN=2048 OUT_LEN=2048 CONC_LIST="$CONC_LIST" OUTDIR=/home/qch/qwen_throughput \
  bash "$HERE/qwen_throughput_sweep.sh"
