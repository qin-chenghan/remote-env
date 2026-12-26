#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。等 235 TP2 ixsys-opt（3 case）跑完，然后用与 32 相同的
#   extract_case.py --ixsys 提取成 JSON（落 235/tmp/tp2torch/ixsys_*.json），
#   并打印摘要（decode_steps / main / tail / post / idle / kernel 分类）。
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

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等 235 TP2 ixsys-opt 完成 + 提取"
  echo

  echo "===== 0. 等 ixsys 跑完（最多 1800s，30s 轮询） ====="
  docker exec "$CT" bash -lc "
    for i in \$(seq 1 60); do
      if ! pgrep -f '[v]llmBench_lite_ixsys_opt_tp2' >/dev/null 2>&1; then echo \"not running i=\$i\"; break; fi
      if [ \$((i % 4)) -eq 0 ]; then echo \"[\$(date '+%F %T')] i=\$i \$(tail -1 $P/ixsys_opt_235_nohup.log 2>/dev/null | cut -c1-110)\"; fi
      sleep 30
    done
  " 2>&1
  echo

  echo "===== 1. nohup 日志尾部 ====="
  docker exec "$CT" bash -lc "tail -20 $P/ixsys_opt_235_nohup.log 2>/dev/null" 2>&1
  echo

  echo "===== 2. 产物 ====="
  docker exec "$CT" bash -lc "
    d=\$(ls -dt $ROOT/tp2-ixsys-opt_* 2>/dev/null | head -1)
    echo \"dir=\$d\"
    for c in \$d/bs8_*; do
      [ -d \"\$c\" ] || continue
      n=\$(basename \$c)
      f=\$c/\$n.ixsys.ptrace
      echo \"  \$n: \$([ -f \$f ] && du -h \$f | cut -f1 || echo 'missing') json=\$([ -f \$c/\$n.json ] && echo yes || echo no)\"
    done
  " 2>&1
  echo

  echo "===== 3. 提取（host 上跑 extract_case.py --ixsys，落 $DEST） ====="
  ls -l "$EX/extract_case.py" 2>&1 | head -2
  d=$(ls -dt "$ROOT"/tp2-ixsys-opt_* 2>/dev/null | head -1)
  echo "dir=$d"
  for c in "$d"/bs8_*; do
    [ -d "$c" ] || continue
    n=$(basename "$c")
    f="$c/$n.ixsys.ptrace"
    [ -f "$f" ] || { echo "  skip $n (no ptrace)"; continue; }
    bd=$(python3 -c "import json;print(json.load(open('$c/$n.json'))['duration'])" 2>/dev/null || echo 0)
    if timeout 900 python3 "$EX/extract_case.py" --ixsys "$f" --bench-duration "$bd" --out "$DEST/ixsys_$n.json" > /tmp/ext_ixsys_$n.log 2>&1; then
      echo "  extracted $n"
    else
      echo "  FAIL $n"; tail -2 /tmp/ext_ixsys_$n.log
    fi
  done
  echo
  echo "===== 4. 摘要 ====="
  python3 - "$DEST" <<'PY' 2>&1
import glob, json, os, sys
D=sys.argv[1]
for p in sorted(glob.glob(os.path.join(D,'ixsys_*.json'))):
    try:
        d=json.load(open(p)); a=d['ixsys']['aggregate']; k=d['ixsys']['kernel_breakdown_dev0']
        print('IXSYS %s: steps=%s period=%.3fms main=%.3f tail=%.3f post=%.3f idle=%.3f | idle_pct=%.2f%%'%(
          os.path.basename(p)[6:-5], a['decode_steps_total'],
          a['median_decode_mean']['period_ms'], a['median_decode_mean']['main_ms'],
          a['median_decode_mean']['tail_ms'], a['median_decode_mean']['post_ms'],
          a['median_decode_mean']['idle_ms'], a['idle_pct']))
        print('   kernel_total=%.2fs count=%d cat=%s'%(k['total_s'], k['count'],
              {c: round(v,2) for c,v in k['categories_s'].items()}))
    except Exception as e:
        print('ERR', os.path.basename(p), e)
PY
  echo
  echo "### 完成：235 ixsys-opt 提取"
} 2>&1 | tee "$OUT"
