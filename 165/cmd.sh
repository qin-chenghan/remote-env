#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。165 上 SGLang 多卡 TP=4 真实 E2E（SGLang 0.5.18 + 昇腾 910B + kunpeng-affinity 补丁）：
#   1) 使用 /home/AgentDemo/Qwen/Qwen3-32B-W8A8（64 heads / 8 KV heads，可整除 TP4；
#      量化走 Ascend modelslim W8A8，SGLang 自动识别）；
#   2) 更新 /home/qch/tools/sglang_new 的 tmp/kunpeng-affinity-sglang-ascend 分支；
#   3) 执行 e2e/run_e2e.sh（NPUS="0 1 2 3" TP=4）：起一次性容器、打 10 个 patch、
#      装独立 dist、单元测试、TP4 启动 SGLang 并发一次 /v1/completions，
#      逐个 scheduler 进程核对亲和性（rank0/1→node6 144-167，rank2/3→node4 96-119）。
#   只占 NPU 0-3；容器退出即删除（KEEP=1 保留）。模型可用 MODEL=/path 覆盖。
#   若确认 NPU 空闲但前置检查误报，可 FORCE=1 重跑。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

REPO="${REPO:-/home/qch/tools/sglang_new}"
BRANCH="tmp/kunpeng-affinity-sglang-ascend"
GIT_URL="https://gitcode.com/qinchenghan/sglang_new.git"
MODEL_LIMIT_GB="${MODEL_LIMIT_GB:-55}"
MODEL_PICK="$DIR/tmp/model.pick"
E2E_NPUS="${E2E_NPUS:-0 1 2 3}"
E2E_TP="${E2E_TP:-4}"
if [ -z "${MODEL:-}" ] && [ -f /home/AgentDemo/Qwen/Qwen3-32B-W8A8/config.json ]; then
  MODEL=/home/AgentDemo/Qwen/Qwen3-32B-W8A8
fi

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 昇腾 SGLang kunpeng-affinity TP4 多卡 E2E（写入；NPU 0-3）"
  echo
  set -x

  echo "== A. 发现可用模型 =="
  python3 - "$MODEL_PICK" "$MODEL_LIMIT_GB" <<'PY'
import json
import os
import sys

pick_file = sys.argv[1]
limit_gb = float(sys.argv[2])
roots = ["/home/models", "/home/AgentDemo", "/home"]
skip_prefix = ("/home/qch",)
skip_names = {".git", "node_modules", "__pycache__", "kap-e2e", "site", "sglang-src"}
skip_words = ("embedding",)

found = {}
for root in roots:
    if not os.path.isdir(root):
        continue
    for dirpath, dirnames, filenames in os.walk(root):
        depth = dirpath[len(root):].count(os.sep)
        dirnames[:] = sorted(
            d for d in dirnames
            if not d.startswith(".") and d not in skip_names
            and not any(os.path.join(dirpath, d).startswith(p) for p in skip_prefix)
        )
        if any(dirpath.startswith(p) for p in skip_prefix):
            dirnames[:] = []
            continue
        if depth >= 4:
            dirnames[:] = []
        if "config.json" not in filenames:
            continue
        model_dir = dirpath
        dirnames[:] = []
        if model_dir in found:
            continue
        try:
            with open(os.path.join(model_dir, "config.json"), errors="replace") as fh:
                cfg = json.load(fh)
        except (OSError, json.JSONDecodeError):
            continue
        archs = cfg.get("architectures") or []
        haystack = " ".join(archs).lower() + " " + model_dir.lower()
        if any(w in haystack for w in skip_words):
            continue
        has_tok = any(
            os.path.exists(os.path.join(model_dir, f))
            for f in ("tokenizer.json", "tokenizer_config.json", "tokenizer.model")
        )
        total = 0
        has_weights = False
        try:
            for dp, _, fs in os.walk(model_dir):
                for f in fs:
                    if f.endswith((".safetensors", ".bin", ".gguf", ".pt", ".pth")):
                        has_weights = True
                    fp = os.path.join(dp, f)
                    if os.path.isfile(fp) and not os.path.islink(fp):
                        total += os.path.getsize(fp)
        except OSError:
            total = -1
        found[model_dir] = (total, has_tok, has_weights, archs)

min_bytes = 0.5 * 1024 ** 3
rows = sorted(found.items(), key=lambda kv: (kv[1][0] if kv[1][0] > 0 else 1 << 62))
print(f"{'size_GB':>9}  {'tok':<5}  {'weights':<8}  path")
cands = []
for path, (total, has_tok, has_weights, archs) in rows:
    gb = total / (1024 ** 3) if total > 0 else -1
    print(f"{gb:9.2f}  {str(has_tok):<5}  {str(has_weights):<8}  {path}  {','.join(archs)}")
    if has_tok and has_weights and total >= min_bytes:
        cands.append((gb, path))

pick, pick_gb = "", ""
if cands:
    pick_gb, pick = cands[0]
with open(pick_file, "w") as fh:
    fh.write(f"{pick}\n{pick_gb if pick else ''}\n")
print(f"-- 选择: {pick or '(无)'}  {pick_gb and f'{pick_gb:.2f}GB'}")
print(f"-- 阈值: {limit_gb:.0f}GB")
PY

  PICKED="$(sed -n '1p' "$MODEL_PICK" 2>/dev/null)"
  PICK_GB="$(sed -n '2p' "$MODEL_PICK" 2>/dev/null)"
  if [ -n "${MODEL:-}" ]; then
    echo "-- 使用指定模型: $MODEL"
  elif [ -n "$PICKED" ] && [ -f "$PICKED/config.json" ]; then
    if [ "${FORCE:-0}" = "1" ] || [ -z "$PICK_GB" ] || \
       python3 -c "import sys; sys.exit(0 if float('$PICK_GB') <= float('$MODEL_LIMIT_GB') else 1)"; then
      MODEL="$PICKED"
      echo "-- 使用发现的最小模型: $MODEL (${PICK_GB}GB)"
    else
      echo "!! 最小可用模型 ${PICK_GB}GB 超过阈值 ${MODEL_LIMIT_GB}GB"
      echo "!! 请用 MODEL=/path/to/model 指定，或 FORCE=1 强制尝试"
      exit 2
    fi
  else
    echo "!! 未发现带 tokenizer 与权重文件（≥0.5GB）的非 embedding 模型"
    echo "!! 请用 MODEL=/path/to/model 指定"
    exit 2
  fi

  echo
  echo "== B. 更新临时分支 $BRANCH =="
  if [ -d "$REPO/.git" ]; then
    echo "-- 已存在仓库: $REPO"
    GIT_TERMINAL_PROMPT=0 git -C "$REPO" fetch -q origin "$BRANCH" || {
      echo "!! fetch 失败（检查 /home/qch/tools/sglang_new 的 remote 与凭据）"; exit 3; }
    CUR="$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null)"
    if [ "$CUR" != "$BRANCH" ]; then
      git -C "$REPO" checkout -q "$BRANCH" || {
        echo "!! 切换到 $BRANCH 失败，当前分支 $CUR，工作区："
        git -C "$REPO" status --short
        exit 3; }
    fi
    git -C "$REPO" merge -q --ff-only "origin/$BRANCH" || {
      echo "!! 无法快进到 origin/$BRANCH（本地可能有改动），工作区："
      git -C "$REPO" status --short
      exit 3; }
  else
    mkdir -p "$(dirname "$REPO")"
    GIT_TERMINAL_PROMPT=0 git clone -q --branch "$BRANCH" --single-branch "$GIT_URL" "$REPO" || {
      echo "!! clone 失败：$GIT_URL ($BRANCH)"; exit 3; }
  fi
  git -C "$REPO" log --oneline -1
  ls "$REPO/patch"/*.patch | wc -l

  echo
  echo "== C. 运行 E2E（NPUS=$E2E_NPUS TP=$E2E_TP）=="
  MODEL="$MODEL" NPUS="$E2E_NPUS" TP="$E2E_TP" FORCE="${FORCE:-0}" KEEP="${KEEP:-0}" \
    SERVE_LOG_COPY="$DIR/tmp/serve-$TS.log" bash "$REPO/e2e/run_e2e.sh"
  rc=$?

  set +x
  echo
  echo "### E2E exit: $rc"
  echo "### 完成：结果见上方 PASS/FAIL；serve.log 在 /home/qch/kap-e2e/serve.log"
  echo "### 请 push 回本仓，日志在 $OUT 的相对路径。"
  # ---- 命令结束 ----
  exit "$rc"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
