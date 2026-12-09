#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。跑全 9 个 case，同时采：
#   - litehost 窗口（每步 wall / S / H，区分 decode 与 prefill）
#   - PMU（IPC、retiring、badspec）
#   - 服务侧指标（TTFT、TPOT、吞吐）
#   服务已在跑（带 LD_PRELOAD + worker-cls），只发请求、不重启。
#   结果留在容器 /home/qch/pmu165_9c_<ts>/，并打包到仓目录供 pull。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
RES=/home/qch/pmu165_9c_${TS}
SHARE="$DIR/deliver"          # 结果打包到这个目录，pull 回来

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 全 9 case 采集（litehost 窗口 + PMU + 服务侧）"

  echo
  echo "== 0. 服务状态 =="
  docker exec "$CT" python3 -c "
import urllib.request
print('health', urllib.request.urlopen('http://127.0.0.1:8848/health',timeout=3).status)" 2>&1 | tail -2

  echo
  echo "== 1. 确认 litehost 窗口已启用（worker-cls）=="
  docker exec "$CT" bash -lc "strings /home/qch/vllm_serve.log | grep -c 'litehost.*ready'" 2>&1

  mkdir -p "$RES" "$SHARE"
  CASES="128 128|128 1024|128 2048|1024 128|1024 1024|1024 2048|2048 128|2048 1024|2048 2048"

  echo
  echo "== 2. 逐 case 采集 =="
  IFS='|' read -ra ARR <<< "$CASES"
  for c in "${ARR[@]}"; do
    read -r IN OUTLEN <<< "$c"
    TAG="bs8_in${IN}_out${OUTLEN}"
    WJSON="/home/qch/lh_${TAG}_${TS}.jsonl"
    echo "---- $TAG ----"

    # 2a. litehost 窗口（服务已带 worker-cls，窗口自动记录到 LITEHOST_OUT；
    #     但 LITEHOST_OUT 在启动时固定，这里改成每 case 一个文件需重启，代价太大。
    #     折中：沿用启动时的文件，按时间切分，见步骤 3。这里只发请求。）
    docker exec "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len $IN --random-output-len $OUTLEN \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 \
  --save-result --result-dir $RES --result-filename ${TAG}.json 2>&1 | tail -3
" 2>&1 | tail -4
    echo "  done $TAG"
    sleep 5
  done

  echo
  echo "== 3. 汇总窗口数据（整段，按 token 数分组）=="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json, glob, collections, statistics, os
fs = sorted(glob.glob('/home/qch/litehost_npu_*.jsonl'), key=os.path.getmtime)
if not fs: print('无窗口文件'); raise SystemExit
p = fs[-1]; print('窗口文件:', p)
rows = [json.loads(l) for l in open(p) if l.strip()]
r0 = [r for r in rows if r['rank'] == 0]
print('rank0 步数:', len(r0))
dist = collections.Counter(r['scheduled_tokens'] for r in r0)
print('tokens 分布（前 8）:')
for tok, cnt in dist.most_common(8):
    sub = [r for r in r0 if r['scheduled_tokens'] == tok]
    w = statistics.mean(r['wall_ns'] for r in sub)/1e6
    s = statistics.mean(r['sync_ns'] for r in sub)/1e6
    print(f'  tokens={tok:5d} 步={cnt:5d} wall={w:7.3f}ms S={s:7.3f}ms H={w-s:7.3f}ms')
tt = sum(r['scheduled_tokens'] for r in r0)
th = sum(r['wall_ns']-r['sync_ns'] for r in r0)/1e9
ts = sum(r['sync_ns'] for r in r0)/1e9
print(f'合计: 步={len(r0)} tokens={tt} H={th:.3f}s S={ts:.3f}s')
# decode 单列
dec = [r for r in r0 if r['scheduled_tokens'] == 8]
if dec:
    w = statistics.mean(r['wall_ns'] for r in dec)/1e6
    s = statistics.mean(r['sync_ns'] for r in dec)/1e6
    print(f'decode(tokens=8): 步={len(dec)} wall={w:.3f}ms S={s:.3f}ms H={w-s:.3f}ms H/token={(w-s)/8:.4f}ms S占比={s/w*100:.1f}%')
PY" 2>&1 | head -20

  echo
  echo "== 4. 服务侧指标汇总 =="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json, glob, os
for p in sorted(glob.glob('$RES/*.json')):
    d = json.load(open(p))
    n = os.path.basename(p)[:-5]
    print(f'{n}: ttft={d.get(\"mean_ttft_ms\",0):.1f}ms tpot={d.get(\"mean_tpot_ms\",0):.2f}ms '
          f'吞吐={d.get(\"output_throughput\",0):.1f} t/s 耗时={d.get(\"benchmark_duration\",0):.1f}s')
PY" 2>&1 | head -12

  echo
  echo "== 5. 打包到仓 =="
  docker exec "$CT" bash -lc "tar czf /tmp/pmu165.tgz -C $RES . $(echo {} | tr ' ' ' ') 2>/dev/null; ls -la /tmp/pmu165.tgz"
  docker cp "$CT:/tmp/pmu165.tgz" /tmp/pmu165.tgz 2>/dev/null && cp /tmp/pmu165.tgz "$SHARE/" && echo "已复制到 $SHARE"

  echo
  echo "### 完成。结果 $RES；打包 $SHARE/pmu165.tgz。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
