#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。把 235 TP2 torch trace 提取成 JSON（同 32 口径），
#   结果落成小文件到 235/tmp/tp2torch/（每份 ~10KB，随 git 带回），
#   日志只打印摘要，避免单条日志过大被拦截。
#   若上次 /tmp/tp2torch_extract_* 里已有产物则直接复用，不重复算。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

EX="$DIR/../192"
ROOT=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
DEST="$DIR/tmp/tp2torch"
mkdir -p "$DEST"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：提取 235 TP2 torch trace -> JSON（同 32 口径，结果落文件）"
  echo

  echo "===== 0. 脚本与旧产物 ====="
  ls -la "$EX/extract_torch_regex.py" "$EX/hg_self.py" 2>&1
  echo "-- 上次 workdir --"
  for w in /tmp/tp2torch_extract_*; do
    [ -d "$w" ] || continue
    echo "  $w: done=$( [ -f "$w/.done" ] && echo yes || echo no ) files=$(ls "$w"/*.json 2>/dev/null | wc -l | tr -d ' ')"
    ls "$w"/*.json 2>/dev/null | head -20
  done
  echo "-- 是否还有提取进程 --"
  pgrep -af 'run.sh|extract_torch_regex|hg_self' | grep -v "$$" | head -5 || echo "无"
  echo

  echo "===== 1. 后台提取（断点续跑，结果写入 $DEST，随 git 带回） ====="
  # 先把已有产物拷进 DEST
  for w in $(ls -dt /tmp/tp2torch_extract_* 2>/dev/null); do
    for f in "$w"/ext_*.json "$w"/hg_*.json; do
      [ -f "$f" ] || continue
      b="$(basename "$f")"
      [ -f "$DEST/$b" ] || cp -f "$f" "$DEST/$b"
    done
  done

  cat > /tmp/tp2torch_extract_run.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
EX="$1"; ROOT="$2"; DEST="$3"
for d in "$ROOT"/tp2-torch-*; do
  [ -d "$d" ] || continue
  tag=$(basename "$d"); tag="${tag#tp2-torch_}"
  for c in "$d"/bs8_*; do
    [ -d "$c" ] || continue
    case_id=$(basename "$c")
    name="${tag}_${case_id}"
    if [ -f "$DEST/ext_$name.json" ] && [ -f "$DEST/hg_$name.json" ]; then
      echo "[reuse] $name"; continue
    fi
    echo "[run] $name $(date +%T)"
    if [ ! -f "$DEST/ext_$name.json" ]; then
      timeout 900 python3 "$EX/extract_torch_regex.py" --torch "$c/trace" --out "$DEST/ext_$name.json" \
        > "$DEST/ext_$name.err" 2>&1 || echo "  ext rc=$? err=$(tail -1 "$DEST/ext_$name.err" 2>/dev/null | cut -c1-100)"
    fi
    if [ ! -f "$DEST/hg_$name.json" ]; then
      r0=$(ls "$c"/trace/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
      [ -n "$r0" ] && timeout 1800 python3 "$EX/hg_self.py" "$r0" --top 30 \
        > "$DEST/hg_$name.json" 2> "$DEST/hg_$name.err" || echo "  hg rc=$? err=$(tail -1 "$DEST/hg_$name.err" 2>/dev/null | cut -c1-100)"
    fi
    echo "[done] $name $(date +%T)"
  done
done
touch "$DEST/.done"
EOS
  chmod +x /tmp/tp2torch_extract_run.sh
  rm -f "$DEST/.done"
  nohup bash /tmp/tp2torch_extract_run.sh "$EX" "$ROOT" "$DEST" > "$DEST/run.log" 2>&1 &
  RPID=$!
  echo "started pid=$RPID（后台继续，未完成也会保留已出的文件）"
  echo "-- 等待（最多 540s，15s 轮询）--"
  for i in $(seq 1 36); do
    if [ -f "$DEST/.done" ]; then echo "DONE i=$i"; break; fi
    if ! kill -0 "$RPID" 2>/dev/null; then echo "EXIT i=$i"; break; fi
    if (( i % 4 == 0 )); then
      echo "[$(date '+%F %T')] i=$i files=$(ls "$DEST"/ext_*.json "$DEST"/hg_*.json 2>/dev/null | wc -l | tr -d ' ') | $(tail -1 "$DEST/run.log" 2>/dev/null | cut -c1-90)"
    fi
    sleep 15
  done
  echo "-- run.log --"; tail -20 "$DEST/run.log" 2>/dev/null
  echo

  echo "===== 2. 产物清单 ====="
  ls -la "$DEST" | head -30
  echo

  echo "===== 3. 摘要（关键指标，完整 JSON 见 $DEST） ====="
  python3 - "$DEST" <<'PY' 2>&1
import glob, json, os, sys
D = sys.argv[1]
def g(d, *ks, default=None):
    x = d
    for k in ks:
        if not isinstance(x, dict) or k not in x: return default
        x = x[k]
    return x
for p in sorted(glob.glob(os.path.join(D, 'ext_*.json'))):
    name = os.path.basename(p)[4:-5]
    try:
        d = json.load(open(p))
        t = d.get('torch', {})
        a = t.get('aggregate') or {}
        r = (t.get('ranks') or [{}])[0]
        print('EXT %s: ranks=%s step_ms=%.2f span=%.1f gap_pct=%.2f idle_pct=%.2f kbusy_pct=%.2f sync_share=%.1f' % (
            name, a.get('ranks'), a.get('step_period_median_ms_mean') or 0, a.get('span_s_total') or 0,
            a.get('inter_gap_pct') or 0, a.get('inter_gap_idle_pct') or 0,
            a.get('visible_kernel_busy_pct') or 0, a.get('sync_wait_share_pct_mean') or 0))
        rt = r.get('cuda_runtime_top') or []
        print('   runtime:', '; '.join('%s=%.1f(%d)' % (x['name'], x['s'], x['count']) for x in rt[:5]))
        kt = r.get('kernel_top') or []
        print('   kernel :', '; '.join('%s=%.1f(%d)' % (x['name'][:38], x['s'], x['count']) for x in kt[:4]))
    except Exception as e:
        print('EXT %s ERROR %s' % (name, e))
for p in sorted(glob.glob(os.path.join(D, 'hg_*.json'))):
    name = os.path.basename(p)[3:-5]
    try:
        d = json.load(open(p))
        if 'error' in d:
            print('HG %s error=%s' % (name, d['error'])); continue
        print('HG %s: T=%.1f S=%.1f H=%.1f scopes=%s cat=%s' % (
            name, d.get('T_s', 0), d.get('S_s', 0), d.get('H_s', 0), d.get('scopes'),
            {k: round(v, 1) for k, v in (d.get('self_by_cat') or {}).items()}))
        ot = d.get('owner_top') or []
        print('   owner:', '; '.join('%s=%.2f' % (x['name'].split('(')[-1][:30], x['s']) for x in ot[:6]))
    except Exception as e:
        print('HG %s ERROR %s' % (name, e))
PY
  echo
  echo "### 完成：235 TP2 torch trace 提取（结果文件在 235/tmp/tp2torch/）"
} 2>&1 | tee "$OUT"
