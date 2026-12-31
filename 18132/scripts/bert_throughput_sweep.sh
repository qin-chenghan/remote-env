#!/usr/bin/env bash
# 18132: BERT 吞吐扫描——在多个 batch 下测 rows/s，找最大吞吐点（极限点已由 maxbs 给出）
#   复用 probe_maxbs_bert.py（新进程、iters 次计时、OOM 退出 3）
#   输出：/home/qch/bert_throughput/<seq>_bs<b>.json 与 sweep.csv
set -uo pipefail

VENV=/home/qch/venv-vllm
PY="$VENV/bin/python"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/probe_maxbs_bert.py"
OUTDIR="${OUTDIR:-/home/qch/bert_throughput}"
ITERS="${ITERS:-10}"
mkdir -p "$OUTDIR" /home/qch/tmp

CLEAN=(env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT
       CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp
       PYTORCH_ALLOC_CONF=expandable_segments:True)

CSV="$OUTDIR/sweep.csv"
[[ -f "$CSV" ]] || echo "seq,batch,ok,mean_ms,rows_per_s,tok_per_s,peak_MB,iters" > "$CSV"

run_one() {
  local seq=$1 b=$2
  local f="$OUTDIR/seq${seq}_bs${b}.json"
  timeout 900 "${CLEAN[@]}" "$PY" "$PROBE" "$seq" "$b" "$ITERS" > "$f" 2>"$OUTDIR/seq${seq}_bs${b}.err"
  local rc=$?
  local line; line=$(tail -1 "$f" 2>/dev/null)
  echo "seq=$seq bs=$b rc=$rc -> $line"
  python3 - "$line" "$seq" "$b" "$ITERS" "$CSV" <<'PY' 2>/dev/null || true
import json,sys
line,seq,b,iters,csv=sys.argv[1:6]
try:
    d=json.loads(line)
    with open(csv,'a') as f:
        f.write(f"{seq},{b},{1 if d.get('ok') else 0},{d.get('mean_ms','')},{d.get('rows_per_s','')},{d.get('tok_per_s','')},{d.get('peak_MB','')},{iters}\n")
except Exception as e:
    print("parse err", e)
PY
}

echo "### bert throughput sweep $(date -u +%FT%TZ) ITERS=$ITERS"
# seq 128: max bs 2851; sweep 64..2851
for b in 64 256 512 1024 1536 2048 2560 2851; do run_one 128 "$b"; done
# seq 256: max 1425
for b in 64 256 512 1024 1280 1425; do run_one 256 "$b"; done
# seq 512: max 712
for b in 64 256 512 712; do run_one 512 "$b"; done

echo
echo "### summary $CSV"
cat "$CSV"
date -u +%FT%TZ > "$OUTDIR/done"
echo "### bert throughput sweep done $(date -u +%FT%TZ)"
