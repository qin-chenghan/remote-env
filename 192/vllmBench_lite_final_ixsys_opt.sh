#!/usr/bin/env bash
# =============================================================================
# 192 版（克隆自 32 同格式）：9 case × ixsys 原始数据采集
#
# 目的：度量“未被 GPU 掩盖的 CPU 侧占端到端”，本质是看窗口内的 GPU 空泡。
# 服务端配置与 1207 all-opt 9case 完全一致（host-opt 全开、v1/v2/qkkv 插件、
# hugetext、compact/采样小图、mimalloc），唯一差异是采样层：
#   MODE=torch → vllm bench serve --profile 起停 torch profiler；HOST_MEASURE 必须 off
#   MODE=ixsys → 外部 ixsys -t cuda 包裹服务进程，每 case 一份 .ptrace
#
# 两种模式都按 case 重启服务，产物目录一一对应，集中放在同一根下：
#   $ROOT/torch/bs8_in128_out128/{trace/,bs8_in128_out128.json,server.log}
#   $ROOT/ixsys/bs8_in128_out128/{bs8_in128_out128.ixsys.ptrace,bs8_in128_out128.json,server.log}
#
# 运行（32 宿主机，容器外即可；脚本内部用容器 venv 的 python）：
#   MODE=torch bash collect_cpu_exposed_9c.sh
#   MODE=ixsys bash collect_cpu_exposed_9c.sh
# 可选：OUTPUT_ROOT / GPU_LIST / PORT / CPU_RANGE / CASE_INTERVAL /
#       NUM_PROMPTS / NUM_WARMUPS / MAX_CONCURRENCY / CASES_FILE / HOST_DRY_RUN /
#       SKIP_EXISTING=1（续跑：已有有效产物的 case 跳过）/ IXSYS_STOP_TIMEOUT
# =============================================================================
set -uo pipefail

MODE="ixsys"
[[ "$MODE" == torch || "$MODE" == ixsys ]] || { echo 'ERROR: MODE=torch|ixsys' >&2; exit 2; }

MODEL_PATH="${MODEL_PATH:-/home/models/Qwen3-32B-W8A8}"
PREFIX="${PREFIX:-/opt/corex311-cpython-vllm}"
PYTHON_BIN="${PYTHON_BIN:-${PREFIX}/bin/python3}"
GPU_LIST="${GPU_LIST:-0,1,2,3}"
GPUS_PER_INSTANCE="${GPUS_PER_INSTANCE:-4}"
PORT="${PORT:-8848}"
NUM_PROMPTS="${NUM_PROMPTS:-100}"
NUM_WARMUPS="${NUM_WARMUPS:-16}"
MAX_CONCURRENCY="${MAX_CONCURRENCY:-8}"
CASE_INTERVAL="${CASE_INTERVAL:-60}"
CPU_RANGE="${CPU_RANGE-64-127}"
ROOT="${OUTPUT_ROOT:-/home/qch/scripts/litehost_perf/vllmBench-final}"
TEST_ID="${TEST_ID:-1219-final-ixsys-opt_$(date +%Y%m%d_%H%M%S)}"
HOST_DRY_RUN="${HOST_DRY_RUN:-0}"
HOST_TOOLKIT="${HOST_TOOLKIT:-/home/qch/scripts/litehost_perf}"

PROFILE_ACTIVE_ITERATIONS="${PROFILE_ACTIVE_ITERATIONS:-2000}"
PROFILE_FLUSH_TIMEOUT="${PROFILE_FLUSH_TIMEOUT:-300}"
VLLM_RPC_TIMEOUT="${VLLM_RPC_TIMEOUT:-1800000}"

IXSYS_BIN="${IXSYS_BIN:-/usr/local/corex/bin/ixsys}"
IXSYS_TRACE="${IXSYS_TRACE:-cuda}"
IXSYS_DEFER="${IXSYS_DEFER:-40}"
IXSYS_PRINT_API="${IXSYS_PRINT_API:-1}"
IXSYS_PRINT_GPU="${IXSYS_PRINT_GPU:-1}"

PLUGIN_PATH="${PLUGIN_PATH:-/home/qch/plugins/prefill_fuse:/home/qch/plugins/qkkv}"
HUGE_ROOT="${HUGE_ROOT:-/home/qch/plugins/hugetext/runtime}"
HUGE_LIBS="${HUGETEXT_LIBS:-libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath}"
EXT_DIR="${TORCH_EXTENSIONS_DIR:-/home/qch/plugins/ext_build}"
MIMALLOC="${MIMALLOC:-on}"
MIMALLOC_LIB="${MIMALLOC_LIB:-/home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6}"

[[ -x "$PYTHON_BIN" ]] || { echo "ERROR: Python 不存在: $PYTHON_BIN" >&2; exit 2; }
[[ -d "$MODEL_PATH" ]] || { echo "ERROR: MODEL_PATH 不是本地目录" >&2; exit 2; }
[[ "$GPUS_PER_INSTANCE" == 4 ]] || { echo 'ERROR: 此版要求四卡 TP=4' >&2; exit 2; }
[[ -f "$HOST_TOOLKIT/procutil.py" ]] || { echo "ERROR: 缺少 $HOST_TOOLKIT/procutil.py" >&2; exit 2; }
if [[ "$MODE" == ixsys ]]; then
    [[ -x "$IXSYS_BIN" ]] || { echo "ERROR: ixsys 不存在: $IXSYS_BIN" >&2; exit 2; }
fi

OUT="${ROOT}/${TEST_ID}"
OUT_LOGS="${OUT}/logs"

CASES=(
    "128 128"
    "128 1024"
    "128 2048"
    "1024 128"
    "1024 1024"
    "1024 2048"
    "2048 128"
    "2048 1024"
    "2048 2048"
)
if [[ -n "${CASES_FILE:-}" ]]; then
    [[ -f "$CASES_FILE" ]] || { echo "ERROR: 找不到 CASES_FILE=$CASES_FILE" >&2; exit 2; }
    mapfile -t CASES < <(grep -Ev '^[[:space:]]*(#|$)' "$CASES_FILE")
fi

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

# 采样/优化残留一律剥离，再由下面的环境块显式打开本次配置。
CLEAN_ENV=(env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD -u LD_AUDIT -u LD_DEBUG -u LD_DEBUG_OUTPUT
    -u LD_BIND_NOT -u LD_PROFILE -u VLLM_TORCH_PROFILER_DIR -u PROFILER_CONFIG -u TORCH_PROFILER_DIR
    -u HUGETEXT_LIBS -u HUGETEXT_REPORT
    -u VLLM_HOST_OPT -u VLLM_HOST_OPT_INPUTS -u VLLM_HOST_OPT_ARENA -u VLLM_HOST_OPT_BOOKKEEPING
    -u VLLM_HOST_OPT_POSITIONS -u VLLM_HOST_OPT_METADATA -u VLLM_HOST_OPT_DIAGNOSTICS
    -u VLLM_HOST_OPT_ARENA_MAX_REQS -u VLLM_PREFILL_FUSE -u VLLM_FUSE_QK_ROPE
    -u VLLM_FUSE_QK_KVSTORE -u VLLM_FUSE_LINEAR_AR -u VLLM_FUSE_GREEDY_MAX -u TORCH_EXTENSIONS_DIR)

SERVER_EXTRA_ENV=(
    UMD_MAXCOMMANDBUFFERNUMBER=256
    UMD_MAXCOMMANDBUFFERSIZE=16384
    VLLM_HOST_OPT=on
    VLLM_HOST_OPT_INPUTS=on
    VLLM_HOST_OPT_ARENA=on
    VLLM_HOST_OPT_BOOKKEEPING=on
    VLLM_HOST_OPT_POSITIONS=on
    VLLM_HOST_OPT_METADATA=on
    VLLM_HOST_OPT_DIAGNOSTICS=0
    VLLM_HOST_OPT_ARENA_MAX_REQS=2048
    TORCH_MODULE_ATTR_FASTPATH=slot_native
    VLLM_PREFILL_FUSE=1
    VLLM_FUSE_QK_ROPE=1
    VLLM_FUSE_QK_KVSTORE=1
    VLLM_FUSE_LINEAR_AR=0
    VLLM_FUSE_GREEDY_MAX=0
)
APP_PATH_ENV=(
    PYTHONPATH="$PLUGIN_PATH:$HUGE_ROOT"
    HUGETEXT_LIBS="$HUGE_LIBS"
    TORCH_EXTENSIONS_DIR="$EXT_DIR"
)

SERVER_PREFIX=()
[[ -n "$CPU_RANGE" ]] && SERVER_PREFIX=(taskset -c "$CPU_RANGE")

COMPILATION_CONFIG='{"cudagraph_mode":"FULL_DECODE_ONLY","mode":0,"compact_greedy":true,"sample_logits_cudagraph":true,"sample_logits_cudagraph_scope":"all_admitted","sample_logits_cudagraph_capture_sizes":[1,2,3,4,5,6,7,8],"sample_logits_cudagraph_max_bytes":67108864}'

SERVER_ARGS=(
    -m vllm.entrypoints.openai.api_server
    --host 127.0.0.1 --port "$PORT" --model "$MODEL_PATH" --trust_remote_code --dtype auto
    --max_model_len 4096 --distributed_executor_backend mp --pipeline_parallel_size 1
    --tensor_parallel_size "$GPUS_PER_INSTANCE" --data_parallel_size 1
    --quantization compressed-tensors --gpu_memory_utilization 0.9 --kv_cache_dtype auto
    --enable_chunked_prefill --compilation-config "$COMPILATION_CONFIG"
    --async-scheduling --no-enable-prefix-caching
)

SERVER_PID=""; BENCH_PID=""; CLEANED=0
CASE_DIR=""; SERVER_LOG=""

cleanup() {
    [[ "$CLEANED" == 1 ]] && return
    CLEANED=1
    if [[ -n "$BENCH_PID" ]]; then
        kill -TERM "$BENCH_PID" 2>/dev/null || true
        wait "$BENCH_PID" 2>/dev/null || true
        BENCH_PID=""
    fi
    stop_server
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

check_gpu_memory() {
    local gpu free_mib
    local -a gpus=()
    IFS=',' read -r -a gpus <<< "$GPU_LIST"
    if ! command -v ixsmi >/dev/null; then log 'WARNING: ixsmi 不可用，跳过显存预检'; return 0; fi
    for gpu in "${gpus[@]}"; do
        free_mib=$(ixsmi --query-gpu=memory.free --format=csv,noheader,nounits -i "$gpu" 2>/dev/null | tr -d ' ')
        if [[ "$free_mib" =~ ^[0-9]+$ ]]; then
            log "GPU $gpu: free=${free_mib} MiB"
            (( free_mib >= 20480 )) || log "WARNING: GPU $gpu 显存偏低，确认没有别的任务在跑"
        else log "WARNING: 无法读取 GPU $gpu 显存"; fi
    done
    return 0
}

wait_for_server() {
    local elapsed=0 code pid_alive
    while (( elapsed < 600 )); do
        if [[ "$MODE" == ixsys ]]; then
            kill -0 "$SERVER_PID" 2>/dev/null || { log "ERROR: ixsys 已退出，查看 $SERVER_LOG"; return 1; }
        else
            kill -0 "$SERVER_PID" 2>/dev/null || { log "ERROR: 服务已退出，查看 $SERVER_LOG"; return 1; }
        fi
        code=$(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${PORT}/health" 2>/dev/null || true)
        [[ "$code" == 200 ]] && { log "服务就绪 (${elapsed}s)"; return 0; }
        sleep 5; elapsed=$((elapsed+5))
    done
    log 'ERROR: 服务启动超时'; return 1
}

verify_hooks() {
    local n
    n=$(find "$CASE_DIR/hugetext" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')
    log "hugetext reports=$n"
    (( n > 0 )) || { log 'ERROR: hugetext 未生效'; return 1; }
    grep -q 'PREFILL_FUSE plugin enabled' "$SERVER_LOG" || { log 'ERROR: v1/v2 插件未加载'; return 1; }
    grep -q 'QKKV_FUSE plugin enabled' "$SERVER_LOG" || { log 'ERROR: qkkv 插件未加载'; return 1; }
    return 0
}

start_server_torch() {
    local profiler_json
    mkdir -p "$CASE_DIR/trace" "$CASE_DIR/hugetext"
    profiler_json=$(printf '{"profiler":"torch","torch_profiler_dir":"%s","delay_iterations":0,"max_iterations":0,"warmup_iterations":0,"active_iterations":%s,"ignore_frontend":true}' \
        "$CASE_DIR/trace" "$PROFILE_ACTIVE_ITERATIONS")
    local -a env_args=(CUDA_VISIBLE_DEVICES="$GPU_LIST" VLLM_ENFORCE_CUDA_GRAPH=1 VLLM_USE_V1=1
        VLLM_RPC_TIMEOUT="$VLLM_RPC_TIMEOUT"
        "${SERVER_EXTRA_ENV[@]}" "${APP_PATH_ENV[@]}" HUGETEXT_REPORT="$CASE_DIR/hugetext")
    if [[ "$MIMALLOC" == on && -f "$MIMALLOC_LIB" ]]; then
        env_args+=(LD_PRELOAD="$MIMALLOC_LIB"
            MIMALLOC_PURGE_DELAY=5000 MIMALLOC_ARENA_IS_NUMA_LOCAL=1 MALLOCSTATS=1)
    fi
    "${CLEAN_ENV[@]}" "${env_args[@]}" "$PYTHON_BIN" "$HOST_TOOLKIT/procutil.py" exec "$OUT/server.process.json" -- \
        "${SERVER_PREFIX[@]}" "$PYTHON_BIN" "${SERVER_ARGS[@]}" --profiler-config "$profiler_json" \
        >> "$SERVER_LOG" 2>&1 &
    SERVER_PID=$!
    log "服务 PID=$SERVER_PID | profiler_dir=$CASE_DIR/trace"
    wait_for_server || return 1
    grep -qE "Profiler with mode|Torch profiling enabled" "$SERVER_LOG" 2>/dev/null \
        || log "WARNING: server.log 未出现 profiler 关键字"
    verify_hooks
}

start_server_ixsys() {
    local trace="$CASE_DIR/${CASE_ID}.ixsys.ptrace"
    mkdir -p "$CASE_DIR/hugetext"
    local -a ix_args=(-o "$trace" -t "$IXSYS_TRACE")
    (( IXSYS_DEFER > 0 )) && ix_args+=(-d "$IXSYS_DEFER")
    [[ "$IXSYS_PRINT_API" == 1 ]] && ix_args+=(--print-api-summary)
    [[ "$IXSYS_PRINT_GPU" == 1 ]] && ix_args+=(--print-gpu-summary)
    local -a app=(env "${APP_PATH_ENV[@]}" HUGETEXT_REPORT="$CASE_DIR/hugetext")
    if [[ "$MIMALLOC" == on && -f "$MIMALLOC_LIB" ]]; then
        app+=(LD_PRELOAD="$MIMALLOC_LIB" MIMALLOC_PURGE_DELAY=5000 MIMALLOC_ARENA_IS_NUMA_LOCAL=1 MALLOCSTATS=1)
    fi
    app+=("$PYTHON_BIN" "${SERVER_ARGS[@]}")
    # ixsys 不能带 LD_PRELOAD（SIGSEGV），CLEAN_ENV 已剥离；应用命令不能用 "--" 分隔。
    "${CLEAN_ENV[@]}" CUDA_VISIBLE_DEVICES="$GPU_LIST" VLLM_ENFORCE_CUDA_GRAPH=1 VLLM_USE_V1=1 \
        "${SERVER_EXTRA_ENV[@]}" "${SERVER_PREFIX[@]}" "$IXSYS_BIN" "${ix_args[@]}" "${app[@]}" \
        >> "$SERVER_LOG" 2>&1 &
    SERVER_PID=$!
    log "ixsys PID=$SERVER_PID | trace=$trace"
    wait_for_server || return 1
    verify_hooks
}

descendants() {
    local root="$1" child
    for child in $(pgrep -P "$root" 2>/dev/null); do
        echo "$child"
        descendants "$child"
    done
}
app_pids() {
    local p
    for p in $(descendants "$SERVER_PID"); do
        [[ -r "/proc/$p/cmdline" ]] || continue
        if tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'vllm.entrypoints.openai.api_server'; then
            echo "$p"
        fi
    done
}

stop_server() {
    [[ -n "$SERVER_PID" ]] || return 0
    if [[ "$MODE" == torch ]]; then
        # profiler 在停服时才把 trace 落盘，给足时间，不要直接用 procutil 的 10s 硬杀。
        log "停止服务 PID=$SERVER_PID（等 profiler 落盘）"
        kill -TERM -- -"$SERVER_PID" 2>/dev/null || kill -TERM "$SERVER_PID" 2>/dev/null || true
        local i=0
        while (( i < PROFILE_FLUSH_TIMEOUT / 3 )); do
            kill -0 "$SERVER_PID" 2>/dev/null || break
            sleep 3; i=$((i+1))
        done
        if kill -0 "$SERVER_PID" 2>/dev/null; then
            log "WARNING: ${PROFILE_FLUSH_TIMEOUT}s 内未退出，SIGKILL"
            kill -KILL -- -"$SERVER_PID" 2>/dev/null || true
        fi
        wait "$SERVER_PID" 2>/dev/null || true
        "${CLEAN_ENV[@]}" "$PYTHON_BIN" "$HOST_TOOLKIT/procutil.py" stop "$OUT/server.process.json" || true
    else
        local pids i
        pids=$(descendants "$SERVER_PID")
        log "停止 vLLM 进程树 (SIGTERM api_server)..."
        app_pids | xargs -r kill -TERM 2>/dev/null || true
        for (( i = 0; i < 30; i++ )); do
            [[ -z "$(app_pids)" ]] && break
            sleep 2
        done
        if [[ -n "$(app_pids)" ]]; then
            log "WARN: 60s 内未退出，SIGKILL"
            app_pids | xargs -r kill -9 2>/dev/null || true
        fi
        for p in $pids; do
            kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null || true
        done
        if kill -0 "$SERVER_PID" 2>/dev/null; then
            local wait_s="${IXSYS_STOP_TIMEOUT:-2700}"
            log "等待 ixsys 转换落盘 .ptrace (最多 ${wait_s}s)..."
            for (( i = 0; i < wait_s; i += 2 )); do
                kill -0 "$SERVER_PID" 2>/dev/null || break
                sleep 2
            done
        fi
        if kill -0 "$SERVER_PID" 2>/dev/null; then
            log "WARN: ixsys ${IXSYS_STOP_TIMEOUT:-2700}s 未退出，kill -9（trace 可能不完整）"
            kill -KILL "$SERVER_PID" 2>/dev/null || true
        fi
    fi
    SERVER_PID=""
    sleep 3
}

verify_torch_trace() {
    local n
    n=$(find "$CASE_DIR/trace" -type f -name '*.pt.trace.json*' 2>/dev/null | wc -l | tr -d ' ')
    log "torch trace 文件数=$n ($(du -sh "$CASE_DIR/trace" 2>/dev/null | cut -f1))"
    (( n >= 4 )) || { log 'ERROR: torch trace 不足 4 个 rank 文件'; return 1; }
    return 0
}

verify_ixsys_trace() {
    local trace="$CASE_DIR/${CASE_ID}.ixsys.ptrace" out
    [[ -f "$trace" ]] || { log "ERROR: trace 不存在: $trace"; return 1; }
    out=$("$PYTHON_BIN" - "$trace" <<'PY' 2>/dev/null
import sqlite3, sys
db = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
def n(t):
    try:
        return db.execute("select count(*) from %s" % t).fetchone()[0]
    except Exception:
        return -1
try:
    bounds = db.execute("select count(*) from trace_bounds where end_ts > start_ts").fetchone()[0]
except Exception:
    bounds = -1
print(n("cuda_kernel_data"), n("cuda_api_data"), n("cuda_nvtx_data"), bounds,
      n("cuda_graph_data"))
PY
)
    read -r kern api nvtx bounds graph <<< "$out"
    log "trace 校验: cuda_kernel=${kern:-?} cuda_graph=${graph:-?} cuda_api=${api:-?} nvtx=${nvtx:-?} bounds_ok=${bounds:-?} ($(du -h "$trace" 2>/dev/null | cut -f1))"
    # trace_bounds 偶发写 0（数据本身完整），窗口由主图推得，不依赖 bounds
    if (( ${bounds:-0} == 0 )); then log 'WARN: trace_bounds 为空，按内核/主图校验通过'; fi
    if [[ "${kern:-0}" -le 0 || "${graph:-0}" -le 0 ]]; then
        log 'ERROR: trace 不完整（无内核或无主图）'; return 1
    fi
    return 0
}

run_bench() {
    local input_len="$1" output_len="$2"
    local -a profile_args=()
    [[ "$MODE" == torch ]] && profile_args=(--profile)
    log "==== $CASE_ID | mode=$MODE | warmup=$NUM_WARMUPS ===="
    "${CLEAN_ENV[@]}" timeout 3600 "$PYTHON_BIN" -m vllm.entrypoints.cli.main bench serve \
        --backend vllm \
        --num_prompts "$NUM_PROMPTS" --num-warmups "$NUM_WARMUPS" --max-concurrency "$MAX_CONCURRENCY" \
        --dataset_name random --random_input_len "$input_len" --random_output_len "$output_len" \
        --host 127.0.0.1 --port "$PORT" --model "$MODEL_PATH" --trust_remote_code \
        --ignore_eos --top_p 1 --top_k -1 --temperature 0 --seed 42 \
        "${profile_args[@]}" \
        --save-result --result-dir "$CASE_DIR" --result_filename "${CASE_ID}.json" \
        > "$CASE_DIR/bench.log" 2>&1 &
    BENCH_PID=$!
    local rc=0
    wait "$BENCH_PID" || rc=$?
    BENCH_PID=""
    (( rc == 0 )) || { log "ERROR: bench 失败 rc=$rc，查看 $CASE_DIR/bench.log"; return "$rc"; }
    log "完成 $CASE_ID"
}

# ---- 参数预检 ----
"${CLEAN_ENV[@]}" "$PYTHON_BIN" - "$GPU_LIST" "$NUM_PROMPTS" "$NUM_WARMUPS" "$MAX_CONCURRENCY" "$CASE_INTERVAL" "${CASES[@]}" <<'PY' || exit 2
import sys
ids, n, w, c, interval, *cases = sys.argv[1:]
if len(ids.split(',')) != 4 or len(set(ids.split(','))) != 4: raise ValueError('需要四张不同 GPU')
if int(n) <= 0 or int(w) < 0 or int(c) <= 0: raise ValueError('请求/预热/并发参数无效')
if float(interval) < 0: raise ValueError('间隔无效')
if not cases or len(cases) != len(set(cases)): raise ValueError('case 列表为空或重复')
for x in cases:
    parts = x.split()
    if len(parts) != 2 or min(map(int, parts)) <= 0 or sum(map(int, parts)) > 4096:
        raise ValueError('case 需要两个正整数且总长 <= 4096')
PY

log "MODE=$MODE | prefix cache=OFF | CPU_RANGE=$CPU_RANGE | GPU=$GPU_LIST | port=$PORT"
log "OUT=$OUT | 每个 case 重启一次服务 | ${#CASES[@]} 个 case"
[[ "$MODE" == torch ]] && log "PROFILE_ACTIVE_ITERATIONS=$PROFILE_ACTIVE_ITERATIONS（仅覆盖 warmup 之后的前 N 个迭代窗口）"

if [[ "$HOST_DRY_RUN" == 1 ]]; then
    if [[ "$MODE" == torch ]]; then
        printf 'SERVER: '; printf '%q ' "${SERVER_PREFIX[@]}" "$PYTHON_BIN" "${SERVER_ARGS[@]}" \
            --profiler-config '<torch json>'; printf '\n'
    else
        printf 'SERVER: '; printf '%q ' "$IXSYS_BIN" -o '<case>.ptrace' -t "$IXSYS_TRACE" \
            --print-api-summary --print-gpu-summary env "${APP_PATH_ENV[@]}" \
            LD_PRELOAD="$MIMALLOC_LIB" "$PYTHON_BIN" "${SERVER_ARGS[@]}"; printf '\n'
    fi
    printf 'BENCH : '; printf '%q ' "$PYTHON_BIN" -m vllm.entrypoints.cli.main bench serve \
        --num_prompts "$NUM_PROMPTS" --num-warmups "$NUM_WARMUPS" --max-concurrency "$MAX_CONCURRENCY" \
        --seed 42; [[ "$MODE" == torch ]] && printf '%s ' --profile; printf '\n'
    printf 'CASES : %s\n' "${CASES[*]}"
    exit 0
fi

if [[ -e "$OUT" && "${SKIP_EXISTING:-0}" != 1 ]]; then log "ERROR: 输出目录已存在: $OUT（换 OUTPUT_ROOT 或先移走旧目录）"; exit 2; fi
FREE_G=$(df --output=avail -BG /home/qch/scripts/litehost_perf 2>/dev/null | tail -1 | tr -dc '0-9')
if [[ -n "$FREE_G" ]] && (( FREE_G < 30 )); then log "ERROR: 可用空间不足 150G（${FREE_G}G）"; exit 2; fi
mkdir -p "$OUT_LOGS"
if [[ ! -e "$OUT/config.txt" ]]; then
{
    echo "mode=$MODE"
    echo "started=$(date -Is)"
    echo "prefix=$PREFIX"
    echo "multi_engine=$(cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown)"
    echo "cpu_range=$CPU_RANGE"
    echo "model_path=$MODEL_PATH"
    echo "gpus=$GPU_LIST tp=$GPUS_PER_INSTANCE port=$PORT"
    echo "prompts=$NUM_PROMPTS concurrency=$MAX_CONCURRENCY warmups=$NUM_WARMUPS interval=$CASE_INTERVAL"
    echo "server_extra_env=${SERVER_EXTRA_ENV[*]}"
    echo "app_path_env=${APP_PATH_ENV[*]}"
    echo "compilation_config=$COMPILATION_CONFIG"
    echo "mimalloc_lib=$MIMALLOC_LIB"
    if [[ "$MODE" == torch ]]; then
        echo "profiler=torch active_iterations=$PROFILE_ACTIVE_ITERATIONS flush_timeout=$PROFILE_FLUSH_TIMEOUT"
    else
        echo "profiler=ixsys trace=$IXSYS_TRACE defer=$IXSYS_DEFER bin=$IXSYS_BIN"
    fi
} > "$OUT/config.txt"
fi

FAILED=0
START_TS=$(date +%s)
for idx in "${!CASES[@]}"; do
    read -r input_len output_len <<< "${CASES[$idx]}"
    CASE_ID="bs${MAX_CONCURRENCY}_in${input_len}_out${output_len}"
    CASE_DIR="$OUT/${CASE_ID}"
    SERVER_LOG="$OUT_LOGS/server_${CASE_ID}.log"
    mkdir -p "$CASE_DIR"

    if [[ "${SKIP_EXISTING:-0}" == 1 && -d "$CASE_DIR" ]]; then
        prev_ok=0
        if [[ "$MODE" == torch ]]; then
            verify_torch_trace >/dev/null 2>&1 && prev_ok=1
        else
            verify_ixsys_trace >/dev/null 2>&1 && prev_ok=1
        fi
        if (( prev_ok )); then
            log "---- [$((idx+1))/${#CASES[@]}] $CASE_ID 已有有效数据，跳过 ----"
            continue
        fi
        log "---- [$((idx+1))/${#CASES[@]}] $CASE_ID 旧数据无效，重跑 ----"
    fi

    log "---- [$((idx+1))/${#CASES[@]}] $CASE_ID ----"
    if [[ "$MODE" == torch ]]; then
        start_server_torch || { FAILED=1; break; }
    else
        start_server_ixsys || { FAILED=1; break; }
    fi
    if ! run_bench "$input_len" "$output_len"; then FAILED=1; fi
    log "$CASE_ID 结束，停服务落盘..."
    stop_server
    if [[ "$MODE" == torch ]]; then
        verify_torch_trace || FAILED=1
    else
        verify_ixsys_trace || FAILED=1
    fi
    (( FAILED == 0 )) || { log "保留诊断：$CASE_DIR"; break; }
    if (( idx < ${#CASES[@]}-1 )); then log "等待 ${CASE_INTERVAL}s"; sleep "$CASE_INTERVAL"; fi
done

ELAPSED=$(( $(date +%s) - START_TS ))
log "全部结束：mode=$MODE elapsed=$((ELAPSED/60))min"
[[ "$FAILED" == 0 ]] || { log "FAILED=1"; exit 2; }
{
    echo '===== 采集清单 ====='
    for spec in "${CASES[@]}"; do
        read -r i o <<< "$spec"
        d="$OUT/bs${MAX_CONCURRENCY}_in${i}_out${o}"
        case "$MODE" in
            torch) art=$(du -sh "$d/trace" 2>/dev/null | cut -f1);;
            *)     art=$(du -h "$d"/*.ptrace 2>/dev/null | cut -f1);;
        esac
        dur=$("$PYTHON_BIN" - "$d" <<'PY' 2>/dev/null
import json,glob,sys
f=glob.glob(sys.argv[1]+'/*.json')
print(round(json.load(open(f[0]))['duration'],1) if f else 'NA')
PY
)
        echo "bs8_in${i}_out${o}: bench_duration=${dur}s artifact=${art:-NA}"
    done
} | tee "$OUT/manifest.txt"
