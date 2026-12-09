#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写���**（新增一个结果目录，不建容器、不改服务）。
#   跑一个 128/128 case 端到端验证打点链路：开 PMU -> vllm bench serve -> 关 PMU -> 出报告。
#   同时采 CPU 时间（线程与进程），验证 top 口径的利用率能不能拿到。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-165-vllm023}"
RES="/home/qch/pmu165/one_${TS}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 PMU 打点端到端验证（128/128 一个 case）"

  echo
  echo "== 0. 服务状态 =="
  docker exec "$CT" python3 -c "
import urllib.request
print('health', urllib.request.urlopen('http://127.0.0.1:8848/health', timeout=3).status)" 2>&1 | tail -2

  echo
  echo "== 1. 跑 128/128（开计数器 -> 发请求 -> 关计数器）=="
  docker exec "$CT" bash -lc "mkdir -p $RES && bash /home/qch/tools/remote-env/165/pmu/pmu_case.sh 128 128 $RES" 2>&1 | tail -12

  echo
  echo "== 2. PMU 报告 =="
  docker exec "$CT" bash -lc "cat $RES/report.json" 2>&1 | head -40

  echo
  echo "== 3. 服务侧指标 =="
  docker exec "$CT" bash -lc "python3 - <<'PY'
import json, glob
for p in glob.glob('$RES/bench.json'):
    d = json.load(open(p))
    for k in ('successful_requests','benchmark_duration','output_throughput','mean_ttft_ms','mean_tpot_ms'):
        if k in d: print(f'  {k} = {d[k]}')
PY" 2>&1 | head -10

  echo
  echo "== 4. 原始计数（对照：0x2011 是否仍为 0）=="
  docker exec "$CT" bash -lc "cat $RES/counts.json" 2>&1

  echo
  echo "### 完成。请 push 回本仓，日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
