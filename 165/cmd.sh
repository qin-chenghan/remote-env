#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（重编 .so + 重启服务）。
#   上次只拦了不带超时的 aclrtSynchronize*，S 几乎为 0。torch_npu 内部走的是
#   aclrtSynchronize*WithTimeout，真正等设备在那里。这次 6 个符号全拦，重跑看 S 是否出现。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
CANNR=/usr/local/Ascend/cann-9.1.0
DEST=/home/qch/scripts/litehost_ascend
OUTJSON=/home/qch/litehost_npu_${TS}.jsonl
TGZ="$DIR/pkg/litehost_ascend_src.tgz"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 拦带超时的同步变体，重跑 128/128"

  echo
  echo "== 1. 重编 .so（6 个同步符号）=="
  mkdir -p "$DEST"; tar xzf "$TGZ" -C "$DEST"
  docker exec "$CT" bash -lc "cd $DEST && python3 build_ascend.py --cann-root $CANNR --out $DEST/liblitehost.so" 2>&1 | tail -5
  echo "-- 导出符号 --"
  nm -D --defined-only "$DEST/liblitehost.so" 2>/dev/null | grep aclrtSynchronize | awk '{print "  "$3}'

  echo
  echo "== 2. 停旧服务并重启 =="
  docker exec "$CT" bash -lc 'pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null; sleep 6' 2>&1
  docker exec -d "$CT" bash -lc "
    source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
    export LD_PRELOAD=$DEST/liblitehost.so
    export LITEHOST_OUT=$OUTJSON
    bash /home/qch/tools/remote-env/165/pmu/run_vllm_lh.sh
  "
  el=0
  while (( el < 720 )); do
    code=$(docker exec "$CT" python3 -c "
import urllib.request
try: print(urllib.request.urlopen('http://127.0.0.1:8848/health',timeout=3).status)
except Exception: print('x')" 2>/dev/null)
    if [ "$code" = "200" ]; then echo "就绪（${el}s）"; break; fi
    sleep 15; el=$((el+15))
    if (( el % 120 == 0 )); then echo "  ${el}s ..."; fi
  done

  echo
  echo "== 3. 跑 128/128 =="
  docker exec "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len 128 --random-output-len 128 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 2>&1 | tail -4
" 2>&1 | tail -5

  echo
  echo "== 4. 窗口数据（按同步类型分开）=="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json, statistics
p='$OUTJSON'
rows=[json.loads(l) for l in open(p) if l.strip()] if __import__('os').path.exists(p) else []
print('窗口数:', len(rows))
if not rows: raise SystemExit
for rank in sorted({r['rank'] for r in rows}):
    rs=[r for r in rows if r['rank']==rank]
    wall=sum(r['wall_ns'] for r in rs)/1e9
    sync=sum(r['sync_ns'] for r in rs)/1e9
    print(f'rank{rank}: 步数={len(rs)} wall={wall:.3f}s S={sync:.3f}s H={wall-sync:.3f}s '
          f'S占比={sync/wall*100:.1f}%')
    print(f'        流同步={sum(r[\"stream_sync_ns\"] for r in rs)/1e9:.3f}s '
          f'事件同步={sum(r[\"event_sync_ns\"] for r in rs)/1e9:.3f}s '
          f'其他={sum(r[\"other_sync_ns\"] for r in rs)/1e9:.3f}s')
    print(f'        调用次数: 流={sum(r[\"stream_sync_calls\"] for r in rs)} '
          f'事件={sum(r[\"event_sync_calls\"] for r in rs)} '
          f'合计={sum(r[\"sync_calls\"] for r in rs)}')
    print(f'        每步平均 wall={statistics.mean(r[\"wall_ns\"] for r in rs)/1e6:.3f}ms '
          f'S={statistics.mean(r[\"sync_ns\"] for r in rs)/1e6:.3f}ms')
PY" 2>&1 | head -20

  echo
  echo "### 完成。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
