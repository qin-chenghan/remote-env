#!/usr/bin/env bash
# 通用 perf 采集：起 serve、发请求、按 worker pid 采 PMU 与热点函数。
# 不依赖 litehost，不插桩。天数与昇腾的差异全部走参数。
#
# 用法：
#   perf_bench.sh -c CONTAINER -m MODEL -g GPUS -p PORT \
#                 -l START_CMD [-i IN_LEN] [-o OUT_LEN] [-n PROMPTS] [-w WARMUPS] [-j CONC] \
#                 [-s SECONDS] [-r RESULT_DIR]
#
# START_CMD 是容器内启动服务的完整命令；脚本用 nohup 起它并记 pid。
set -uo pipefail

CT=""; MODEL=""; GPUS=""; PORT=8848; START_CMD=""
IN_LEN=128; OUT_LEN=128; PROMPTS=100; WARMUPS=16; CONC=8
SECONDS_PERF=10; RESULT_DIR=""; HEALTH_PATH="/health"

die() { echo "ERROR: $*" >&2; exit 2; }

while getopts "c:m:g:p:l:i:o:n:w:j:s:r:h:" opt; do
  case "$opt" in
    c) CT="$OPTARG";;
    m) MODEL="$OPTARG";;
    g) GPUS="$OPTARG";;
    p) PORT="$OPTARG";;
    l) START_CMD="$OPTARG";;
    i) IN_LEN="$OPTARG";;
    o) OUT_LEN="$OPTARG";;
    n) PROMPTS="$OPTARG";;
    w) WARMUPS="$OPTARG";;
    j) CONC="$OPTARG";;
    s) SECONDS_PERF="$OPTARG";;
    r) RESULT_DIR="$OPTARG";;
    h) HEALTH_PATH="$OPTARG";;
    *) die "未知参数";;
  esac
done

[ -n "$CT" ] || die "缺 -c 容器名"
[ -n "$MODEL" ] || die "缺 -m 模型路径"
[ -n "$START_CMD" ] || die "缺 -l 启动命令"

RESULT_DIR="${RESULT_DIR:-/tmp/perf_bench_$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$RESULT_DIR"
LOG="$RESULT_DIR/serve.log"
echo "结果目录: $RESULT_DIR"

# ---------- 1. 停掉可能占端口的旧服务 ----------
if docker exec "$CT" bash -lc "command -v ss >/dev/null && ss -ltn 2>/dev/null | grep -q ':$PORT '" 2>/dev/null; then
  echo "端口 $PORT 被占，先停掉旧服务"
  docker exec "$CT" bash -lc 'pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null; sleep 5'
fi

# ---------- 2. 起服务 ----------
echo "启动服务..."
docker exec -d "$CT" bash -lc "cd /root && $START_CMD > $LOG 2>&1"
sleep 5

# ---------- 3. 等就绪 ----------
echo "等待就绪（最多 12 分钟）..."
el=0; ok=0
while (( el < 720 )); do
  code=$(docker exec "$CT" python3 -c "
import urllib.request
try: print(urllib.request.urlopen('http://127.0.0.1:$PORT$HEALTH_PATH',timeout=3).status)
except Exception: print('x')" 2>/dev/null)
  if [ "$code" = "200" ]; then echo "就绪（${el}s）"; ok=1; break; fi
  sleep 15; el=$((el+15))
  if (( el % 120 == 0 )); then
    echo "  ${el}s ..."
    # 进程死了就别等了
    if ! docker exec "$CT" bash -lc 'ps -ef | grep -q "[v]llm.entrypoints"'; then
      echo "服务进程已退出"; break
    fi
  fi
done
if [ "$ok" != "1" ]; then
  echo "!! 服务未就绪，日志尾部："
  docker exec "$CT" bash -lc "strings $LOG | tail -30"
  exit 1
fi

# ---------- 4. 找 rank0 worker 的宿主 pid ----------
WPID=$(docker exec "$CT" bash -lc "
python3 - <<'PY'
import re
log = open('$LOG', errors='replace').read()
found = {}
for m in re.finditer(r'\(Worker pid=(\d+)\).*?\brank=(\d+)\b', log):
    found.setdefault(int(m.group(2)), int(m.group(1)))
print(found.get(0, ''))
PY" | tr -d '\r')
# 容器若是 host pid 模式，容器内 pid 即宿主 pid；否则用进程名在宿主上找
if [ -n "$WPID" ] && [ -d "/proc/$WPID" ] && grep -q "VLLM::Worker" "/proc/$WPID/cmdline" 2>/dev/null; then
  echo "rank0 worker 宿主 pid = $WPID（容器内 pid 可直接用）"
else
  WPID=$(ps -eo pid,args | grep "VLLM::Worker_TP0" | grep -v grep | awk '{print $1}' | head -1)
  echo "rank0 worker 宿主 pid = ${WPID:-未找到}（按进程名定位）"
fi
[ -n "${WPID:-}" ] || { echo "!! 找不到 rank0 worker"; exit 1; }

# ---------- 5. 后台发请求 ----------
echo "发请求：${PROMPTS} prompts, in$IN_LEN/out$OUT_LEN, 并发 $CONC..."
docker exec -d "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts $PROMPTS --num-warmups $WARMUPS --max-concurrency $CONC \
  --dataset-name random --random-input-len $IN_LEN --random-output-len $OUT_LEN \
  --host 127.0.0.1 --port $PORT --model $MODEL --trust-remote-code \
  --ignore-eos --top-p 1 --top-k -1 --temperature 0 --seed 42 \
  --save-result --result-dir $RESULT_DIR --result-filename bench.json" > "$RESULT_DIR/bench.log" 2>&1
sleep 15   # 跳过预热和前几秒

# ---------- 6. perf stat ----------
echo
echo "== perf stat（${SECONDS_PERF}s）=="
# -t 只采主线程（tid == pid），排除运行库的后台线程
perf stat -t "$WPID" -e task-clock,cycles,instructions,branches,branch-misses,context-switches \
  -- sleep "$SECONDS_PERF" 2>&1 | tee "$RESULT_DIR/perf_stat.txt" | grep -E "task-clock|cycles|instructions|branches|context|insn per|seconds|not supported" | sed 's/  */ /g'

# ---------- 7. perf record ----------
echo
echo "== perf record（${SECONDS_PERF}s）=="
perf record -t "$WPID" -g -F 999 -o "$RESULT_DIR/lh.data" -- sleep "$SECONDS_PERF" 2>&1 | tail -2
echo "--- 热点函数（用户态占比 >= 0.8%）---"
perf report -i "$RESULT_DIR/lh.data" --stdio --no-children -g none --percent-limit 0.8 2>/dev/null \
  | grep -vE "^#|^$" | head -25 | tee "$RESULT_DIR/hot.txt"

echo
echo "--- 用户态 / 内核态 ---"
perf report -i "$RESULT_DIR/lh.data" --stdio --no-children -g none 2>/dev/null \
  | awk '/kernel.kallsyms/{k+=$1} /\.so|python/{u+=$1} END{printf "  内核=%.1f%%  用户态=%.1f%%\n", k, u}'

# ---------- 8. 等 bench 收尾，打印结果 ----------
wait_time=0
while [ ! -s "$RESULT_DIR/bench.json" ] && (( wait_time < 900 )); do sleep 10; wait_time=$((wait_time+10)); done
echo
echo "== 服务侧指标 =="
docker exec "$CT" python3 -c "
import json
d=json.load(open('$RESULT_DIR/bench.json'))
for k in ('successful_requests','benchmark_duration','output_throughput','mean_ttft_ms','mean_tpot_ms','mean_itl_ms'):
    if k in d: print(f'  {k} = {d[k]:.4f}' if isinstance(d[k],float) else f'  {k} = {d[k]}')
" 2>&1

echo
echo "== 结果文件 =="
ls -la "$RESULT_DIR"
echo "### 完成。结果在 $RESULT_DIR"
