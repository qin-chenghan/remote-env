#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。补齐 235 TP2 torch-opt 的 1/2048、2048/1 两档提取
#   （extract_torch_regex + hg_self + memcpy/gap 同口径），输出到 235/tmp/tp2torch/。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
ROOT=$P/vllmBench-tp2-final
EX="$DIR/../192"
DEST="$DIR/tmp/tp2torch"
mkdir -p "$DEST"

extract_one() {
  local mode="$1" tag="$2" case_name="$3" out_name="$4"
  local trace_dir
  if [ "$mode" = torch ]; then
    trace_dir="$ROOT/$tag/$case_name/trace"
  else
    trace_dir="$ROOT/$tag/$case_name"
  fi
  echo "-- $tag $case_name"
  if [ "$mode" = torch ]; then
    docker exec "$CT" bash -lc "ls -la $trace_dir 2>/dev/null | head -8"
    timeout 1200 python3 "$EX/extract_torch_regex.py" --torch "$trace_dir" --out "$DEST/ext_$out_name.json" > /tmp/ext_$out_name.log 2>&1 \
      && echo "   ext ok" || { echo "   ext FAIL"; tail -3 /tmp/ext_$out_name.log; }
    local r0
    r0=$(ls "$trace_dir"/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
    [ -n "$r0" ] && timeout 1200 python3 "$EX/hg_self.py" "$r0" --top 30 > "$DEST/hg_$out_name.json" 2>/tmp/hg_$out_name.log \
      && echo "   hg ok"
  else
    docker exec "$CT" bash -lc "ls -la $trace_dir 2>/dev/null | head -8"
    timeout 1200 python3 "$EX/extract_case.py" --ixsys "$trace_dir" --out "$DEST/ixsys_$case_name.json" > /tmp/ixsys_$out_name.log 2>&1 \
      && echo "   ixsys ok" || { echo "   ixsys FAIL"; tail -3 /tmp/ixsys_$out_name.log; }
  fi
}

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：补齐 235 TP2 torch-opt 的 1/2048、2048/1 提取"
  echo

  echo "===== 0. 源 trace 确认 ====="
  docker exec "$CT" bash -lc "
    for c in bs8_in1_out2048 bs8_in2048_out1; do
      echo \"-- \$c\"
      ls -la $ROOT/tp2-torch-opt_20261226_125416/\$c/trace/ 2>/dev/null | head -8
    done
  " 2>&1
  echo

  echo "===== 1. 提取 torch-opt 1/2048 与 2048/1 ====="
  extract_one torch tp2-torch-opt_20261226_125416 bs8_in1_out2048 opt_125416_bs8_in1_out2048
  extract_one torch tp2-torch-opt_20261226_125416 bs8_in2048_out1 opt_125416_bs8_in2048_out1
  echo

  echo "===== 2. 摘要 ====="
  python3 - "$DEST" <<'PY' 2>&1
import json, os, sys
D = sys.argv[1]
for name in ["opt_125416_bs8_in1_out2048", "opt_125416_bs8_in2048_out1"]:
    p = os.path.join(D, f'ext_{name}.json')
    if os.path.exists(p):
        try:
            d = json.load(open(p))['torch']
            a = d['aggregate']
            print('EXT %s: step=%.3fms span=%.1fs kbusy=%.2f%% gap=%.2f%% idle=%.2f%% sync=%.1f%%' % (
                name, a['step_period_median_ms_mean'], a['span_s_total'], a['visible_kernel_busy_pct'],
                a['inter_gap_pct'], a['inter_gap_idle_pct'], a['sync_wait_share_pct_mean']))
        except Exception as e:
            print('EXT %s: parse error %s' % (name, e))
    p = os.path.join(D, f'hg_{name}.json')
    if os.path.exists(p):
        try:
            d = json.load(open(p))
            print('HG  %s: T=%.1f S=%.1f H=%.1f cat=%s' % (
                name, d['T_s'], d['S_s'], d['H_s'], {k: round(v, 1) for k, v in d['self_by_cat'].items()}))
        except Exception as e:
            print('HG %s: parse error %s' % (name, e))
PY
  echo
  echo "### 完成：235 torch-opt 两档提取"
} 2>&1 | tee "$OUT"
