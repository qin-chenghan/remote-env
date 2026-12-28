#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。等 235 TP2 base torch 128/128 跑完并导出：日志、产物、
#   bench 指标，以及 trace 提取（extract_torch_regex + hg_self）成 JSON。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
EX="$DIR/../192"
DEST="$DIR/tmp/tp2torch"
mkdir -p "$DEST"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等 235 base torch 128/128 完成并提取"
  echo

  echo "===== 0. 等跑完（最多 600s，15s 轮询） ====="
  docker exec "$CT" bash -lc "
    log=\$(ls -t $P/torch_base128_235_*.log 2>/dev/null | head -1)
    for i in \$(seq 1 40); do
      if ! pgrep -f '[v]llmBench_lite_torch_base_tp2' >/dev/null 2>&1; then echo \"done i=\$i\"; break; fi
      if [ \$((i % 4)) -eq 0 ]; then echo \"[\$(date '+%F %T')] i=\$i \$(tail -1 \$log 2>/dev/null | cut -c1-110)\"; fi
      sleep 15
    done
    echo '-- log tail --'; tail -12 \"\$log\" 2>/dev/null
  " 2>&1
  echo

  echo "===== 1. 产物目录 ====="
  docker exec "$CT" bash -lc "
    d=\$(ls -dt $P/vllmBench-tp2-final/tp2-torch-base128_* 2>/dev/null | head -1)
    echo \"dir=\$d\"
    [ -n \"\$d\" ] && { cat \$d/manifest.txt 2>/dev/null; echo; ls -la \$d/bs8_in128_out128/ 2>/dev/null; ls -la \$d/bs8_in128_out128/trace/ 2>/dev/null; }
  " 2>&1
  echo

  echo "===== 2. bench 指标 ====="
  docker exec "$CT" bash -lc "
    d=\$(ls -dt $P/vllmBench-tp2-final/tp2-torch-base128_* 2>/dev/null | head -1)
    [ -n \"\$d\" ] && cat \$d/bs8_in128_out128/bs8_in128_out128.json 2>/dev/null
    echo
    [ -n \"\$d\" ] && grep -E 'Benchmark duration|Successful|output token|mean_ttft|mean_tpot' \$d/bs8_in128_out128/bench.log 2>/dev/null | head -8
  " 2>&1
  echo

  echo "===== 3. 提取（host 上跑 extract_torch_regex + hg_self） ====="
  d=$(ls -dt "$P"/vllmBench-tp2-final/tp2-torch-base128_* 2>/dev/null | head -1)
  echo "dir=$d"
  if [ -n "$d" ] && [ -d "$d/bs8_in128_out128/trace" ]; then
    name="base128_$(basename "$d" | sed 's/^tp2-torch-//')"
    timeout 900 python3 "$EX/extract_torch_regex.py" --torch "$d/bs8_in128_out128/trace" --out "$DEST/ext_$name.json" > /tmp/ext_128.log 2>&1 && echo "  ext ok" || tail -2 /tmp/ext_128.log
    r0=$(ls "$d"/bs8_in128_out128/trace/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
    [ -n "$r0" ] && timeout 900 python3 "$EX/hg_self.py" "$r0" --top 30 > "$DEST/hg_$name.json" 2>/tmp/hg_128.log && echo "  hg ok"
    python3 - "$DEST" "$name" <<'PY' 2>&1
import json, sys, os
D, name = sys.argv[1], sys.argv[2]
p = os.path.join(D, f'ext_{name}.json')
if os.path.exists(p):
    d = json.load(open(p))['torch']
    a = d['aggregate']; r = d['ranks'][0]
    print('EXT: ranks=%s step_med=%.3fms span=%.1fs kbusy=%.2f%% gap=%.2f%% idle=%.2f%%' % (
        a['ranks'], a['step_period_median_ms_mean'], a['span_s_total'], a['visible_kernel_busy_pct'],
        a['inter_gap_pct'], a['inter_gap_idle_pct']))
    print('   kernel_top:', [(x['name'][:40], round(x['s'],2), x['count']) for x in r['kernel_top'][:4]])
    print('   runtime:', [(x['name'], round(x['s'],2), x['count']) for x in r['cuda_runtime_top'][:5]])
p = os.path.join(D, f'hg_{name}.json')
if os.path.exists(p):
    d = json.load(open(p))
    print('HG: T=%.1f S=%.1f H=%.1f cat=%s' % (d['T_s'], d['S_s'], d['H_s'], {k: round(v,1) for k,v in d['self_by_cat'].items()}))
    print('   owner_top:', [(x['name'].split('): ')[-1][:32], round(x['s'],2)) for x in d['owner_top'][:6]])
PY
  fi
  echo
  echo "### 完成：235 base torch 128/128 导出"
} 2>&1 | tee "$OUT"
