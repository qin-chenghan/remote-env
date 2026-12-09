#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（新增结果目录，不建容器、不改服务）。
#   上一轮打点绑到了容器内的 pid 945（宿主上不相干），数据不可信。
#   根因：pmu_probe.py 在容器内运行，ps 只能看到容器内编号。
#   改为：pmu_probe.py 在**宿主**运行（宿主能按进程名找到 VLLM::Worker_TP0 的真实 pid），
#         容器内只负责用 vllm bench serve 发请求。两者用同一结果目录交换状态。
#   先做 128/128 一个 case 验证，确认 IPC 落在合理量级（32 上是 1.79）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-165-vllm023}"
RES="/home/qch/pmu165/one_${TS}"
PROBE=/home/qch/tools/remote-env/165/pmu/pmu_probe.py

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 PMU 打点验证（宿主探测 + 容器发请求）128/128"

  echo
  echo "== 0. 服务 =="
  docker exec "$CT" python3 -c "
import urllib.request
print('health', urllib.request.urlopen('http://127.0.0.1:8848/health', timeout=3).status)" 2>&1 | tail -2
  echo "-- 宿主上的 rank0 进程 --"
  ps -eo pid,args | grep "VLLM::Worker_TP0" | grep -v grep | cut -c1-80

  echo
  echo "== 1. 宿主上开计数器 =="
  mkdir -p "$RES"
  python3 "$PROBE" start --out "$RES" || { echo "START_FAILED"; exit 1; }
  cat "$RES/base.json" 2>/dev/null | head -3

  echo
  echo "== 2. 容器内发请求（128/128）=="
  docker exec "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve \
  --backend vllm --num-prompts 100 --num-warmups 16 --max-concurrency 8 \
  --dataset-name random --random-input-len 128 --random-output-len 128 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 \
  --save-result --result-dir /tmp --result-filename bench_128_128.json
" > "$RES/bench.log" 2>&1
  echo "bench rc=$?"
  tail -6 "$RES/bench.log" | cut -c1-130

  echo
  echo "== 3. 宿主上关计数器并出报告 =="
  python3 "$PROBE" stop --out "$RES" || { echo "STOP_FAILED"; exit 1; }
  python3 "$PROBE" report --out "$RES" 2>&1

  echo
  echo "== 4. 服务侧指标 =="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json
d = json.load(open('/tmp/bench_128_128.json'))
for k in ('successful_requests','benchmark_duration','output_throughput','mean_ttft_ms','mean_tpot_ms'):
    if k in d: print(f'  {k} = {d[k]}')
PY" 2>&1 | head -8

  echo
  echo "### 完成。结果目录 $RES。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
