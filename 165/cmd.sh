#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（重启服务验证延迟安装钩子的版本）。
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
  echo "### script: 验证延迟安装钩子 + 收窄窗口，跑 128/128"

  echo
  echo "== 1. 停旧服务并重启 =="
  docker exec "$CT" bash -lc 'pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null; sleep 6' 2>&1
  docker exec -d "$CT" bash -lc "
    source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
    export LD_PRELOAD=$LH/liblitehost.so
    export LITEHOST_OUT=$OUTJSON
    bash /home/qch/tools/remote-env/165/pmu/run_vllm_lh.sh
  "
  el=0; ok=0
  while (( el < 720 )); do
    code=$(docker exec "$CT" python3 -c "
import urllib.request
try: print(urllib.request.urlopen('http://127.0.0.1:8848/health',timeout=3).status)
except Exception: print('x')" 2>/dev/null)
    if [ "$code" = "200" ]; then echo "就绪（${el}s）"; ok=1; break; fi
    # 进程死了就别再等
    alive=$(docker exec "$CT" bash -lc 'ps -ef | grep -c "[v]llm.entrypoints"' 2>/dev/null)
    if [ "${alive:-0}" = "0" ] && (( el > 60 )); then
      echo "服务进程已退出（${el}s）"; break
    fi
    sleep 15; el=$((el+15))
    if (( el % 120 == 0 )); then echo "  ${el}s ..."; fi
  done

  echo
  echo "== 2. 启动日志：litehost 与报错 =="
  docker exec "$CT" bash -lc "strings /home/qch/vllm_serve.log | grep -iE 'litehost|Traceback|RuntimeError' | tail -8" 2>&1

  if [ "$ok" != "1" ]; then
    echo
    echo "!! 服务未就绪，停止。"
    echo "### 完成（失败）。日志在 $OUT"
  else
    echo
    echo "== 3. 跑 128/128 =="
    docker exec "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len 128 --random-output-len 128 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 2>&1 | tail -5
" 2>&1 | tail -6

    echo
    echo "== 4. 窗口数据（按 token 数分组）=="
    docker exec "$CT" bash -lc "python3 - <<'PY'
import json, collections, statistics, os
p='$OUTJSON'
rows=[json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []
if not rows:
    print('无窗口数据'); raise SystemExit
r0=[r for r in rows if r['rank']==0]
print('rank0 步数:', len(r0))
dist=collections.Counter(r['scheduled_tokens'] for r in r0)
print('tokens 分布:')
for tok,cnt in dist.most_common(6):
    sub=[r for r in r0 if r['scheduled_tokens']==tok]
    w=statistics.mean(r['wall_ns'] for r in sub)/1e6
    s=statistics.mean(r['sync_ns'] for r in sub)/1e6
    print(f'  tokens={tok:5d} 步={cnt:5d} wall={w:7.3f}ms S={s:7.3f}ms H={w-s:7.3f}ms H/token={(w-s)/tok:7.4f}')
tt=sum(r['scheduled_tokens'] for r in r0)
th=sum(r['wall_ns']-r['sync_ns'] for r in r0)/1e9
ts=sum(r['sync_ns'] for r in r0)/1e9
print(f'合计: 步={len(r0)} tokens={tt} H={th:.3f}s S={ts:.3f}s 每token H={th/tt*1e3:.4f}ms')
PY" 2>&1 | head -16
    echo
    echo "### 完成。窗口文件 $OUTJSON；日志在 $OUT"
  fi
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
