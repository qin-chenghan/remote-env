#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。等 235 串行复测（serial-base_1024 / serial-opt_1024）跑完并导出：
#   summary.csv、host_report FINAL/rank 行、逐 step 的 T/S/H 均值，
#   并与 12-25 并行的 tp2-base/opt_162654 并排对比。
#   注意：本脚本不启动任何服务；重复执行只读，安全。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：等串行复测跑完 + 导出对比"
  echo

  echo "===== 0. 等链结束（最多 1500s；只读轮询） ====="
  docker exec "$CT" bash -lc "
    for i in \$(seq 1 50); do
      if ! pgrep -f '[c]hain_235_serial_check' >/dev/null 2>&1; then echo \"chain not running i=\$i\"; break; fi
      if [ \$((i % 2)) -eq 0 ]; then
        echo \"[\$(date '+%F %T')] i=\$i \$(ls -t $P/chain_235_serial_check_*.log 2>/dev/null | head -1 | xargs -r tail -1 | cut -c1-110)\"
      fi
      sleep 30
    done
  " 2>&1
  echo

  echo "===== 1. 链日志 ====="
  docker exec "$CT" bash -lc "
    f=\$(ls -t $P/chain_235_serial_check_*.log 2>/dev/null | head -1)
    echo \"log=\$f\"
    grep -E 'START|END|ABORT|ALL DONE|服务就绪|完成 bs8|ERROR|FATAL|停止本次|等待' \"\$f\" 2>/dev/null | tail -25
  " 2>&1
  echo

  echo "===== 2. serial-* 结果 ====="
  docker exec "$CT" bash -lc "
    for t in serial-base_1024 serial-opt_1024; do
      d=\$(ls -dt $P/vllmBench-tp2/\${t}_* 2>/dev/null | head -1)
      echo \"== \$d\"
      [ -n \"\$d\" ] || continue
      [ -f \$d/summary.csv ] && cat \$d/summary.csv || echo '(no summary.csv)'
      [ -f \$d/host_summary/report.txt ] && grep -E '^FINAL|^  rank[0-9]' \$d/host_summary/report.txt || echo '(no host report)'
    done
  " 2>&1
  echo

  echo "===== 3. 逐 step T/S/H 对比（串行 vs 12-25 并行） ====="
  docker exec -i "$CT" python3 - "$P/vllmBench-tp2" <<'PY' 2>&1
import csv, glob, os, re, sys
root = sys.argv[1]
SCOPE = re.compile(r'execute_context_(\d+)\((\d+)\)_generation_(\d+)\((\d+)\)')
def kind(s):
    m = SCOPE.match(s or '')
    return 'prefill' if m and int(m.group(1)) > 0 else 'decode'
def stats(d):
    out = []
    for f in sorted(glob.glob(os.path.join(d, 'litehost', 'bs8_in1024_out1024', 'rank*_pid*.csv'))):
        rows = list(csv.DictReader(open(f)))
        dec = [r for r in rows if kind(r['scope']) == 'decode']
        if not dec: continue
        n = len(dec)
        T = sum(int(r['total_ns']) for r in dec) / n / 1e6
        S = sum(int(r['sync_ns']) for r in dec) / n / 1e6
        out.append((n, T, S, T - S))
    return out
def avg(xs):
    if not xs: return None
    return (sum(x[0] for x in xs)/len(xs), sum(x[1] for x in xs)/len(xs),
            sum(x[2] for x in xs)/len(xs), sum(x[3] for x in xs)/len(xs))
def one(label, d):
    if not d or not os.path.isdir(d): return
    st = stats(d); a = avg(st)
    if a:
        print('%-30s T/step=%8.3f  S/step=%8.3f  H/step=%8.3f  n=%d ranks=%d  ts=%s' % (
            label, a[1], a[2], a[3], int(a[0]), len(st), os.path.basename(d)))
    else:
        print('%-30s 无 litehost CSV (%s)' % (label, d))
dg = lambda pat: (sorted(glob.glob(os.path.join(root, pat))) or [None])[-1]
one('serial-base (1024/1024)', dg('serial-base_1024_*'))
one('serial-opt  (1024/1024)', dg('serial-opt_1024_*'))
one('12-25 并行 base (162654)', dg('tp2-base_20261225_162654'))
one('12-25 并行 opt  (162654)', dg('tp2-opt_20261225_162654'))
PY
  echo
  echo "### 完成：串行复测导出"
} 2>&1 | tee "$OUT"
