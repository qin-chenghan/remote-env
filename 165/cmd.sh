#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（重启服务，带 litehost 窗口控制）。
#   用 --worker-cls litehost_npu.LightHostNPUWorker 起服务，每步 execute_model 开一次窗口。
#   跑一个 128/128，看窗口数据：每步的 wall_ns 与 sync_ns，据此算 H 和 S。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
LH=/home/qch/scripts/litehost_ascend
OUTJSON=/home/qch/litehost_npu_${TS}.jsonl

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 带 litehost 窗口起服务并跑 128/128"

  echo
  echo "== 1. 停旧服务 =="
  docker exec "$CT" bash -lc 'pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null; sleep 6; ps -ef | grep -c "[v]llm.entrypoints"' 2>&1 | tail -2

  echo
  echo "== 2. 带 LD_PRELOAD + worker-cls 起服务 =="
  docker exec -d "$CT" bash -lc "
    source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
    export LD_PRELOAD=$LH/liblitehost.so
    export LITEHOST_OUT=$OUTJSON
    export LITEHOST_DEBUG=0
    bash /home/qch/tools/remote-env/165/pmu/run_vllm_lh.sh
  "
  echo "已启动；等待就绪（最多 12 分钟）"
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
  echo "== 3. 启动日志：litehost ready 与报错 =="
  docker exec "$CT" bash -lc "grep -iE 'litehost|Traceback|Error' /home/qch/vllm_serve.log | head -15" 2>&1

  echo
  echo "== 4. 跑 128/128 =="
  docker exec "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len 128 --random-output-len 128 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 \
  --save-result --result-dir /tmp --result-filename lh_128.json 2>&1 | tail -5
" 2>&1 | tail -7

  echo
  echo "== 5. 窗口数据统计 =="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json, statistics
p='$OUTJSON'
rows=[]
try:
    for line in open(p):
        line=line.strip()
        if line: rows.append(json.loads(line))
except FileNotFoundError:
    print('没有窗口数据文件'); raise SystemExit
print('窗口数:', len(rows))
if not rows: raise SystemExit
for rank in sorted({r[\"rank\"] for r in rows}):
    rs=[r for r in rows if r[\"rank\"]==rank]
    wall=sum(r[\"wall_ns\"] for r in rs)/1e9
    sync=sum(r[\"sync_ns\"] for r in rs)/1e9
    print(f'rank{rank}: 步数={len(rs)} wall={wall:.3f}s S={sync:.3f}s H={wall-sync:.3f}s '
          f'sync_calls={sum(r[\"sync_calls\"] for r in rs)} '
          f'平均每步 wall={statistics.mean(r[\"wall_ns\"] for r in rs)/1e6:.3f}ms'
          f' S={statistics.mean(r[\"sync_ns\"] for r in rs)/1e6:.3f}ms')
PY" 2>&1 | tail -12

  echo
  echo "### 完成。窗口文件在容器内 $OUTJSON；日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
