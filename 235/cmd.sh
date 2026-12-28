#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（起服务跑压测，不改环境）。验证 B：235 TP2 opt 绑核收窄到 64 线程
#   （CPU_RANGE=192-255，同 32 的 192-255；基线 opt 是 192-287=96 线程），单 case 1024/1024，
#   GPU 仍 2,3（NUMA2）。一条指令：预检→前台跑→导出逐 step T/S/H + bench 指标。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
P=/home/qch/scripts/litehost_perf
IX="$(command -v ixsmi 2>/dev/null || true)"
[ -z "$IX" ] && [ -x /usr/local/corex/bin/ixsmi ] && IX=/usr/local/corex/bin/ixsmi
STAMP=$(date +%Y%m%d_%H%M%S)
TID="serial-opt64_1024_${STAMP}"
RUN_DIR="$P/vllmBench-tp2/$TID"
RERUN=0

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：B 组验证 — 235 TP2 opt CPU_RANGE=192-255（64 线程）单 case 1024/1024"
  echo

  echo "===== 1. 预检 ====="
  if [ -n "$IX" ]; then timeout 15 "$IX" 2>&1 | sed -n '1,40p'; fi
  busy=0
  if [ -n "$IX" ]; then
    timeout 15 "$IX" 2>/dev/null | awk '
      /^\| *[0-9]+ +Iluvatar/ { idx=$2+0; next }
      idx>=0 && idx<=3 && /^\| N\/A/ {
        n=split($0,a,"|"); if(n>=3){ t=a[2]; sub(/^ *N\/A +/,"",t); sub(/C.*/,"",t); m=a[3]; sub(/^ */,"",m); sub(/MiB.*/,"",m); print idx, t, m }
        idx=-1
      }' > /tmp/gpu_info.txt
    cat /tmp/gpu_info.txt
    while read -r g t m; do
      echo "gpu$g: temp=${t}C mem=${m}MiB"
      if [[ "$m" =~ ^[0-9]+$ ]] && [ "$m" -gt 200 ]; then echo "gpu$g 显存被占用 ${m}MiB"; busy=1; fi
      if [[ "$t" =~ ^[0-9]+$ ]] && [ "$t" -gt 60 ]; then echo "gpu$g 温度过高 ${t}C"; busy=1; fi
    done < /tmp/gpu_info.txt
  fi
  if ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' >/dev/null; then echo "端口被占用"; busy=1; fi
  if pgrep -f 'qwen3-8b-w8a8' >/dev/null 2>&1; then echo "存在 qwen3-8b-w8a8 进程"; busy=1; fi
  if [ "$(docker inspect -f '{{.State.Running}}' "$CT" 2>/dev/null)" != "true" ]; then
    docker start "$CT" >/dev/null 2>&1 && sleep 5 || true
  fi
  uptime
  if [ "$busy" -ne 0 ]; then
    echo "ABORT: GPU/端口/进程不空闲"
  else
    echo "OK: 空闲，可启动"
    RERUN=1
  fi
  echo

  if [ "$RERUN" -eq 1 ]; then
    echo "===== 2. 前台跑 opt 1024/1024（CPU_RANGE=192-255，64 线程）====="
    docker exec "$CT" bash -lc "
      unset PYTHONPATH PYTHONHOME
      cd $P
      printf '1024 1024\n' > $P/case_only_1024.txt
      env GPU_LIST=2,3 CPU_RANGE=192-255 PORT=8849 CASES_FILE=$P/case_only_1024.txt \
        TEST_ID=$TID bash $P/vllmBench_lite_opt_tp2.sh
    " 2>&1 | tail -30
    echo

    echo "===== 3. 结果 ====="
    docker exec "$CT" bash -lc "ls -la $RUN_DIR 2>/dev/null | head -15; echo; cat $RUN_DIR/summary.csv 2>/dev/null; echo; grep -E '^FINAL|^  rank' $RUN_DIR/host_summary/report.txt 2>/dev/null | head -6"
    echo

    echo "===== 4. 逐 step T/S/H（litehost CSV，formal_work + decode scope）====="
    docker exec "$CT" python3 - "$RUN_DIR" <<'PY' 2>&1
import csv, glob, os, sys
root = sys.argv[1]
for f in sorted(glob.glob(os.path.join(root, 'litehost', 'bs8_in1024_out1024', 'rank*_pid*.csv'))):
    rows = [r for r in csv.DictReader(open(f)) if r['phase'] == 'formal_work' and 'execute_context_0' in r['scope']]
    n = len(rows)
    if not n: continue
    def m(k): return sum(int(r[k] or 0) for r in rows) / n / 1e6
    S = sorted(int(r['sync_ns'] or 0) / 1e6 for r in rows)
    T = sorted(int(r['total_ns']) / 1e6 for r in rows)
    pc = lambda v, p: v[int(n * p)]
    print('%s n=%d T=%.3f S=%.3f H=%.3f | S p10=%.3f p50=%.3f p90=%.3f p99=%.3f | sync_calls=%.2f graph=%.2f' % (
        os.path.basename(f)[:6], n, m('total_ns'), m('sync_ns'), m('total_ns') - m('sync_ns'),
        pc(S, .1), pc(S, .5), pc(S, .9), pc(S, .99),
        sum(int(r['stream_sync_calls'] or 0) for r in rows) / n,
        sum(int(r['graph_launch_calls'] or 0) for r in rows) / n))
PY
    echo
    echo "### 完成：B 组（64 线程）单 case 结果"
  else
    echo "### 未启动：预检未通过"
  fi
} 2>&1 | tee "$OUT"
