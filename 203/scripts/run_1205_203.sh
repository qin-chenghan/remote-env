#!/usr/bin/env bash
# 203 两臂顺序采集：纯 base 9 case → 9 case + v1/v2/qkkv 三个插件。
# 必须在容器内执行（由 cmd.sh 调起）：
#   docker exec corex5-py311 bash -lc 'cd /home/qch/opt203 && bash run_1205_203.sh'
# 结果目录：/home/qch/opt203/runs/{base,opt}
set -uo pipefail

ROOT="${ROOT:-/home/qch/opt203}"
PLUGIN="${PLUGIN:-$ROOT/plugin}"
BUILD="${BUILD:-$ROOT/build}"
BENCH="${BENCH:-/home/qch/scripts/litehost_perf}"
CASES="${CASES:-$BENCH/cases_9.txt}"
PREFIX="${PREFIX:-/opt/corex311}"
MIN_FREE_GB="${MIN_FREE_GB:-2}"
NUM_PROMPTS="${NUM_PROMPTS:-100}"
NUM_WARMUPS="${NUM_WARMUPS:-16}"
MAX_CONCURRENCY="${MAX_CONCURRENCY:-8}"
CASE_INTERVAL="${CASE_INTERVAL:-60}"
LOG="${ROOT}/driver.log"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"; }
die() { log "ABORT: $*"; touch "${ROOT}/DRIVER_FAILED_1205"; exit 1; }

mkdir -p "$ROOT"
rm -f "${ROOT}/DRIVER_DONE_1205" "${ROOT}/DRIVER_FAILED_1205"

# ---------------- 前置检查（只读） ----------------
log "==== preflight ===="
log "host=$(uname -m) kernel=$(uname -r) cpus=$(nproc)"
for f in procutil.py lhctl.py bench_driver.py light_host_worker.py analyze_litehost.py liblitehost.so; do
    [[ -f "$BENCH/$f" ]] || die "工具包缺 $BENCH/$f"
done
[[ -x "$PREFIX/bin/python3" ]] || die "缺 venv: $PREFIX"
[[ -f "$BENCH/vllmBench_lite_base.sh" ]] || die "缺基线脚本"
[[ -f "$CASES" ]] || die "缺 case 文件: $CASES"
[[ -f "$PLUGIN/vllm_prefill_fuse/__init__.py" ]] || die "缺 prefill 插件: $PLUGIN"
[[ -f "$PLUGIN/vllm_qkkv_fuse/__init__.py" ]] || die "缺 qkkv 插件: $PLUGIN"
[[ -f "$PLUGIN/vllm_prefill_fuse-0.0.1.dist-info/entry_points.txt" ]] || die "缺 prefill dist-info"
[[ -f "$PLUGIN/vllm_qkkv_fuse-0.0.1.dist-info/entry_points.txt" ]] || die "缺 qkkv dist-info"

free_gb=$(df -BG --output=avail /home | tail -1 | tr -dc '0-9')
log "/home 可用: ${free_gb}G（要求 >= ${MIN_FREE_GB}G；两臂约 500M + JIT 构建）"
(( free_gb >= MIN_FREE_GB )) || die "/home 空间不足"

if pgrep -af 'vllm.entrypoints.openai.api_server' >/dev/null 2>&1; then die "已有 vllm 服务在跑，先停掉"; fi
if pgrep -af '[/]usr/local/corex/bin/ixsys' >/dev/null 2>&1; then die "已有 ixsys 进程在跑，先停掉"; fi
if ss -ltn 2>/dev/null | grep -qE ':8848[[:space:]]'; then die "8848 已被占用"; fi

for name in base opt; do
    [[ -e "$ROOT/runs/$name" ]] && die "结果目录已存在: $ROOT/runs/$name（先移走）"
    [[ -e "$ROOT/work/$name" ]] && die "残留工作目录: $ROOT/work/$name（先移走）"
done
log "cases:"; sed 's/^/  /' "$CASES" | tee -a "$LOG"

# ---------------- 插件冒烟 + JIT 预编译（不启服务） ----------------
log "==== plugin smoke + JIT prebuild ===="
mkdir -p "$BUILD"
if ! env PYTHONPATH="$PLUGIN" TORCH_EXTENSIONS_DIR="$BUILD" \
        VLLM_PREFILL_FUSE=1 VLLM_FUSE_QK_ROPE=1 VLLM_FUSE_QK_KVSTORE=1 \
        "$PREFIX/bin/python3" - <<'PY' 2>&1 | tee -a "$LOG"
import importlib.metadata as md
import os
import vllm  # vllm/__init__ 会触发 general plugins 加载（PYTHONPATH 上有本插件）
import vllm.model_executor.models.qwen3 as q


def _ep(name):
    for e in md.entry_points().select(group="vllm.general_plugins"):
        if e.name == name:
            return e.load()
    raise RuntimeError(f"entry point not found: {name}")


# 自动加载没生效时补一次；已生效则不重复 register（qkkv 无重复保护）
if q.Qwen3MLP.forward.__module__ != "vllm_prefill_fuse":
    _ep("prefill_fuse")()
if q.Qwen3Attention.forward.__module__ != "vllm_qkkv_fuse":
    _ep("qkkv_fuse")()

mods = {
    "Qwen3MLP.forward": q.Qwen3MLP.forward.__module__,
    "Qwen3DecoderLayer.forward": q.Qwen3DecoderLayer.forward.__module__,
    "Qwen3Attention.forward": q.Qwen3Attention.forward.__module__,
    "Qwen3Model.forward": q.Qwen3Model.forward.__module__,
}
for k, v in mods.items():
    print(f"SMOKE {k} <- {v}")
assert mods["Qwen3MLP.forward"] == "vllm_prefill_fuse", "v1 not applied"
assert mods["Qwen3DecoderLayer.forward"] == "vllm_prefill_fuse", "v1 decoder not applied"
assert mods["Qwen3Attention.forward"] == "vllm_qkkv_fuse", "qkkv not applied"
assert mods["Qwen3Model.forward"] == "vllm_qkkv_fuse", "qkkv model hook not applied"
from vllm_qkkv_fuse.kernel import get_module

m = get_module()
print("SMOKE qkkv kernel:", m.__name__, os.path.dirname(getattr(m, "__file__", "")))
print("SMOKE OK")
PY
then
    die "插件冒烟或 JIT 预编译失败，见上方输出"
fi

# ---------------- 两臂顺序采集 ----------------
run_arm() {
    local name="$1"; shift
    local tid="opt203_${name}"
    local work="$ROOT/work/$name"
    log "START $name | TEST_ID=$tid"
    mkdir -p "$work" "$ROOT/runs"
    if ! ( cd "$work" && env TEST_ID="$tid" PREFIX="$PREFIX" HOST_TOOLKIT="$BENCH" \
            CASES_FILE="$CASES" NUM_PROMPTS="$NUM_PROMPTS" NUM_WARMUPS="$NUM_WARMUPS" \
            MAX_CONCURRENCY="$MAX_CONCURRENCY" CASE_INTERVAL="$CASE_INTERVAL" HOST_MEASURE=lite \
            "$@" bash "$BENCH/vllmBench_lite_base.sh" ) >> "$LOG" 2>&1; then
        log "FAIL $name（诊断保留在 $work）"
        touch "${ROOT}/DRIVER_FAILED_1205"
        return 1
    fi
    if [[ ! -d "$work/vllmBench/$tid" ]]; then
        log "FAIL $name：完成但找不到 $work/vllmBench/$tid"
        touch "${ROOT}/DRIVER_FAILED_1205"
        return 1
    fi
    mv "$work/vllmBench/$tid" "$ROOT/runs/$name" || { touch "${ROOT}/DRIVER_FAILED_1205"; return 1; }
    rmdir "$work/vllmBench" "$work" 2>/dev/null || true
    log "DONE $name -> $ROOT/runs/$name"
}

run_arm base || exit 1

run_arm opt \
    PYTHONPATH="$PLUGIN" \
    TORCH_EXTENSIONS_DIR="$BUILD" \
    VLLM_PREFILL_FUSE=1 \
    VLLM_FUSE_QK_ROPE=1 \
    VLLM_FUSE_QK_KVSTORE=1 || exit 1

# ---------------- 汇总 ----------------
for a in base opt; do
    echo "==== $a summary ====" | tee -a "$LOG"
    if [[ -f "$ROOT/runs/$a/summary.csv" ]]; then
        head -1 "$ROOT/runs/$a/summary.csv" | tee -a "$LOG"
        tail -n +2 "$ROOT/runs/$a/summary.csv" | tee -a "$LOG"
    else
        log "缺 $ROOT/runs/$a/summary.csv"
    fi
done

touch "${ROOT}/DRIVER_DONE_1205"
log "==== 两臂全部完成 ===="
