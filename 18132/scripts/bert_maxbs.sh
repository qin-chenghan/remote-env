#!/usr/bin/env bash
# 18132: BERT 最大 bs 探测（seq 128/256/512；每个候选 bs 新进程，iters=1 判边界，极限点 30 次）
#   约定：先扫 seq128（预估 max_bs ≈ 2918），再 256（≈1459）、512（≈729）。
#   输出：/home/qch/bert_maxbs/<seq>_bs<b>_i<iters>.json 逐行；汇总 /home/qch/bert_maxbs/summary.txt
set -uo pipefail

VENV=/home/qch/venv-vllm
PY="$VENV/bin/python"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/probe_maxbs_bert.py"
OUTDIR=/home/qch/bert_maxbs
mkdir -p "$OUTDIR" /home/qch/tmp

CLEAN=(env -u PYTHONPATH -u LD_PRELOAD -u LD_AUDIT
       CUDA_VISIBLE_DEVICES=0 TMPDIR=/home/qch/tmp
       PYTORCH_ALLOC_CONF=expandable_segments:True)

probe() { # seq bs iters -> prints json line, rc 0 ok / 3 OOM
  local seq=$1 b=$2 it=$3
  local f="$OUTDIR/probe_seq${seq}_bs${b}_i${it}.json"
  timeout 900 "${CLEAN[@]}" "$PY" "$PROBE" "$seq" "$b" "$it" > "$f" 2>"$OUTDIR/probe_seq${seq}_bs${b}_i${it}.err"
  local rc=$?
  tail -1 "$f"
  return $rc
}

# 单档二分：已知 ok_lo < OOM_hi（或 hi 就是上界）
find_edge() { # seq lo hi
  local seq=$1 lo=$2 hi=$3
  echo "### find_edge seq=$seq lo=$lo hi=$hi"
  # 确认 hi 是 OOM（若不是则上推）
  local rc
  probe "$seq" "$hi" 1 >/dev/null; rc=$?
  while [[ $rc -eq 0 ]]; do lo=$hi; hi=$(( hi * 5 / 4 )); probe "$seq" "$hi" 1 >/dev/null; rc=$?; done
  while (( hi - lo > 1 )); do
    local mid=$(( (lo + hi) / 2 ))
    probe "$seq" "$mid" 1 >/dev/null; rc=$?
    if [[ $rc -eq 0 ]]; then lo=$mid; else hi=$mid; fi
    echo "  seq=$seq edge bracket: lo=$lo hi=$hi"
  done
  echo "  EDGE seq=$seq max_bs=$lo (bs+1=$hi OOM)"
  echo "seq=$seq max_bs=$lo" >> "$OUTDIR/edges.txt"
  # 极限点吞吐 30 次
  probe "$seq" "$lo" 30
}

: > "$OUTDIR/edges.txt"
: > "$OUTDIR/summary.txt"

# seq128：预估 2918（2^18*1.43/128）。下界先验 2048 ok，上界 3072 大概率 OOM
find_edge 128 2048 3072
# seq256 预估 ~1459
find_edge 256 1024 1536
# seq512 预估 ~729
find_edge 512 512 768

echo
echo "### BERT maxbs edges"
cat "$OUTDIR/edges.txt"
date -u +%FT%TZ > "$OUTDIR/done"
echo "### bert maxbs done"
