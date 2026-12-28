#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（起服务跑压测，不改环境）。重跑 235 TP2 base torch 单 case 128/128：
#   一条指令跑完：预检（GPU 温度/显存/端口/进程）→ 旧异常目录挪 _bad → 前台采集 →
#   extract_torch_regex + hg_self 提取并打印摘要 → 结束。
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
IX="$(command -v ixsmi 2>/dev/null || true)"
[ -z "$IX" ] && [ -x /usr/local/corex/bin/ixsmi ] && IX=/usr/local/corex/bin/ixsmi
RERUN=0
NAME=""
RUNDIR=""

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重跑 235 TP2 base torch 128/128（含预检与提取）"
  echo

  echo "===== 1. 预检：GPU 温度/显存、端口、进程、容器 ====="
  echo "ixsmi=$IX"
  if [ -n "$IX" ]; then
    timeout 15 "$IX" 2>&1 | sed -n '1,40p'
  fi
  # 从 ixsmi 列表解析 GPU 0/1 的温度与显存（本机 ixsmi 不支持 --query-gpu 的 temperature.gpu）
  gpu_info() {
    timeout 15 "$IX" 2>/dev/null | awk '
      /^\| *[0-9]+ +Iluvatar/ { idx=$2+0; next }
      idx>=0 && idx<=1 && /^\| N\/A/ {
        # 行格式: | N/A  29C   P0       N/A / N/A    | 66MiB / 32768MiB     | 0%        Default    |
        n=split($0, a, "|")
        if (n>=3) {
          t=a[2]; sub(/^ *N\/A +/, "", t); sub(/C.*/, "", t)
          m=a[3]; sub(/^ */, "", m); sub(/MiB.*/, "", m)
          print idx, t, m
        }
        idx=-1
      }' 2>/dev/null
  }
  chk_temp() {
    local g t m
    while read -r g t m; do
      if [[ "$t" =~ ^[0-9]+$ ]]; then echo "$t"; else echo 99; fi
    done < <(gpu_info)
  }
  if [ -n "$IX" ]; then
    for i in $(seq 1 60); do
      mapfile -t tl < <(chk_temp)
      hi=0
      for t in "${tl[@]}"; do [ "$t" -gt 60 ] && hi=1; done
      if [ "$hi" -eq 0 ]; then echo "GPU 0/1 当前温度 (${tl[*]}) ≤60C"; break; fi
      echo "[$(date '+%F %T')] GPU 0/1 温度 (${tl[*]}) 仍 >60C（$((i*15))s/900s），等降温..."
      sleep 15
    done
  fi
  busy=0
  if [ -n "$IX" ]; then
    while read -r g t m; do
      echo "gpu$g: temp=${t}C mem_used=${m}MiB"
      if [[ "$m" =~ ^[0-9]+$ ]] && [ "$m" -gt 200 ]; then echo "gpu$g 显存已被占用 ${m} MiB"; busy=1; fi
      if [[ "$t" =~ ^[0-9]+$ ]] && [ "$t" -gt 60 ]; then echo "gpu$g 温度过高 ${t}C（需 <60C）"; busy=1; fi
    done < <(gpu_info)
  fi
  if ss -lnt 2>/dev/null | grep -E ':(8848|8849)[[:space:]]' >/dev/null; then echo "端口被占用"; busy=1; fi
  if pgrep -f 'qwen3-8b-w8a8' >/dev/null 2>&1; then echo "存在 qwen3-8b-w8a8 进程"; busy=1; fi
  if [ "$(docker inspect -f '{{.State.Running}}' "$CT" 2>/dev/null)" != "true" ]; then
    echo "容器未运行，尝试 docker start"
    docker start "$CT" >/dev/null 2>&1 && sleep 5 || true
  fi
  uptime
  if [ "$busy" -ne 0 ]; then
    echo "ABORT: GPU 忙碌/过热或端口占用，不启动"
  else
    echo "OK: GPU 0/1 空闲且温度正常，可启动"
    RERUN=1
  fi
  echo

  if [ "$RERUN" -eq 1 ]; then
    echo "===== 2. 旧异常目录挪到 _bad/ ====="
    docker exec "$CT" bash -lc "
      mkdir -p $P/vllmBench-tp2-final/_bad
      for d in $P/vllmBench-tp2-final/tp2-torch-base128_20261228_105938; do
        [ -d \"\$d\" ] && { mv \"\$d\" $P/vllmBench-tp2-final/_bad/\$(basename \"\$d\")_gpu_contention && echo \"moved \$(basename \"\$d\")\"; }
      done
    " 2>&1
    echo

    echo "===== 3. 前台采集 base torch 128/128（跑完才继续） ====="
    STAMP=$(date +%Y%m%d_%H%M%S)
    NAME="base128_${STAMP}"
    RUNDIR="$P/vllmBench-tp2-final/tp2-torch-base128_${STAMP}"
    docker exec "$CT" bash -lc "
      unset PYTHONPATH PYTHONHOME
      cd $P
      printf '128 128\n' > $P/case_only_128_128.txt
      env PREFIX=/home/z00992651/opt/corex311 GPU_LIST=0,1 CPU_RANGE=0-95 PORT=8848 \
        CASES_FILE=$P/case_only_128_128.txt TEST_ID=tp2-torch-base128_${STAMP} \
        bash $P/vllmBench_lite_torch_base_tp2.sh
    " 2>&1 | tail -25
    echo "-- 结果目录 --"
    docker exec "$CT" bash -lc "ls -la $RUNDIR/bs8_in128_out128/ 2>/dev/null; ls -la $RUNDIR/bs8_in128_out128/trace/ 2>/dev/null"
    echo "-- bench 指标 --"
    docker exec "$CT" bash -lc "
      cat $RUNDIR/bs8_in128_out128/bs8_in128_out128.json 2>/dev/null; echo
      grep -E 'Benchmark duration|Successful|output token|mean_ttft|mean_tpot' $RUNDIR/bs8_in128_out128/bench.log 2>/dev/null | head -8
    "
    echo

    echo "===== 4. 提取（host 上跑 extract_torch_regex + hg_self） ====="
    if [ -d "$RUNDIR/bs8_in128_out128/trace" ]; then
      timeout 900 python3 "$EX/extract_torch_regex.py" --torch "$RUNDIR/bs8_in128_out128/trace" --out "$DEST/ext_$NAME.json" > /tmp/ext_128.log 2>&1 && echo "  ext ok" || tail -2 /tmp/ext_128.log
      r0=$(ls "$RUNDIR"/bs8_in128_out128/trace/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
      [ -n "$r0" ] && timeout 900 python3 "$EX/hg_self.py" "$r0" --top 30 > "$DEST/hg_$NAME.json" 2>/tmp/hg_128.log && echo "  hg ok"
      python3 - "$DEST" "$NAME" <<'PY' 2>&1
import json, sys, os
D, name = sys.argv[1], sys.argv[2]
p = os.path.join(D, f'ext_{name}.json')
if os.path.exists(p):
    d = json.load(open(p))['torch']
    a = d['aggregate']
    print('EXT: ranks=%s step_med=%.3fms span=%.1fs kbusy=%.2f%% gap=%.2f%% idle=%.2f%%' % (
        a['ranks'], a['step_period_median_ms_mean'], a['span_s_total'], a['visible_kernel_busy_pct'],
        a['inter_gap_pct'], a['inter_gap_idle_pct']))
    for r in d['ranks']:
        print('  %s steps=%d step_med=%.2f gap%%=%.1f idle%%=%.1f' % (
            r['file'][:5], r['steps'], r['step_period_median_ms'], r['inter_gap_share_pct'], r['inter_gap_idle_pct']))
        print('   kernel:', [(x['name'][:38], round(x['s']/x['count']*1000,3), x['count']) for x in r['kernel_top'][:4]])
p = os.path.join(D, f'hg_{name}.json')
if os.path.exists(p):
    d = json.load(open(p))
    print('HG: T=%.1f S=%.1f H=%.1f cat=%s' % (d['T_s'], d['S_s'], d['H_s'], {k: round(v,1) for k,v in d['self_by_cat'].items()}))
PY
    else
      echo "trace 目录不存在：$RUNDIR/bs8_in128_out128/trace"
    fi
    echo
    echo "### 完成：235 base torch 128/128（$NAME）采集与提取"
  else
    echo "### 未启动：预检未通过（GPU 忙碌/过热/端口占用）"
  fi
} 2>&1 | tee "$OUT"
