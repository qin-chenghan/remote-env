#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（运行本地提取脚本，不改服务/配置）。
#   用 32 同一套 extract_torch_regex.py + hg_self.py 把 235 TP2 torch trace
#   提取成 JSON（与 32 的 extract / extract_hg 同口径），并回传紧凑 JSON。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

EX="$DIR/../192"
ROOT=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
W=/tmp/tp2torch_extract_$$

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：提取 235 TP2 torch trace -> JSON（同 32 口径）"
  echo

  echo "===== 0. 脚本存在性 ====="
  ls -la "$EX/extract_torch_regex.py" "$EX/hg_self.py" 2>&1
  echo

  echo "===== 1. trace 文件 ====="
  ls -la "$ROOT"/*/bs8_*/trace/rank*.pt.trace.json.gz 2>&1
  echo

  echo "===== 2. 启动后台提取 ====="
  mkdir -p "$W"
  cat > "$W/run.sh" <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
EX="$1"; ROOT="$2"; W="$3"
for d in "$ROOT"/tp2-torch-*; do
  tag=$(basename "$d"); tag="${tag#tp2-torch-}"
  for c in "$d"/bs8_*; do
    case_id=$(basename "$c")
    name="${tag}_${case_id}"
    python3 "$EX/extract_torch_regex.py" --torch "$c/trace" --out "$W/ext_$name.json" \
      > "$W/ext_$name.err" 2>&1
    r0=$(ls "$c"/trace/rank0.*.pt.trace.json.gz 2>/dev/null | head -1)
    python3 "$EX/hg_self.py" "$r0" --top 30 > "$W/hg_$name.json" 2> "$W/hg_$name.err"
    echo "$(date +%F' '%T) done $name"
  done
done
touch "$W/.done"
EOS
  chmod +x "$W/run.sh"
  nohup bash "$W/run.sh" "$EX" "$ROOT" "$W" > "$W/run.log" 2>&1 &
  RPID=$!
  echo "started pid=$RPID workdir=$W"
  echo

  echo "===== 3. 等待提取完成（最多 2400s，15s 轮询） ====="
  for i in $(seq 1 160); do
    if [[ -f "$W/.done" ]]; then echo "DONE i=$i"; break; fi
    if ! kill -0 "$RPID" 2>/dev/null; then echo "EXIT i=$i"; break; fi
    if (( i % 4 == 0 )); then
      echo "[$(date '+%F %T')] i=$i files=$(ls "$W"/ext_*.json "$W"/hg_*.json 2>/dev/null | wc -l | tr -d ' ') last=$(tail -1 "$W/run.log" 2>/dev/null | cut -c1-80)"
    fi
    sleep 15
  done
  echo "-- run.log --"; cat "$W/run.log" 2>/dev/null
  echo "-- errors --"; cat "$W"/*.err 2>/dev/null | head -20
  echo

  echo "===== 4. 提取结果（紧凑 JSON） ====="
  python3 - "$W" <<'PY' 2>&1
import glob, json, os, sys
W = sys.argv[1]
for p in sorted(glob.glob(os.path.join(W, 'ext_*.json'))):
    try:
        d = json.load(open(p))
        print('@@EXT ' + os.path.basename(p)[4:-5])
        print(json.dumps(d, separators=(',', ':'), ensure_ascii=False))
    except Exception as e:
        print('@@EXT_ERR', os.path.basename(p), e)
for p in sorted(glob.glob(os.path.join(W, 'hg_*.json'))):
    try:
        d = json.load(open(p))
        print('@@HG ' + os.path.basename(p)[3:-5])
        print(json.dumps(d, separators=(',', ':'), ensure_ascii=False))
    except Exception as e:
        print('@@HG_ERR', os.path.basename(p), e)
PY
  echo
  echo "### 完成：235 TP2 torch trace 提取"
} 2>&1 | tee "$OUT"
