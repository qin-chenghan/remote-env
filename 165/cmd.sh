#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。在 165（昇腾 910B）验证已合入 boostkit/sglang 的 kpaffinity 插件：
#   1) 取 boostkit/sglang 的 sglang-v0.5.18-CPU-tuning 分支（已含 PR #5）的 9 个补丁；
#   2) 在常驻容器 sglang-serve-new 内重建最小基线、按序应用补丁；
#   3) 安装插件独立 dist（先卸载镜像自带同名入口点）；
#   4) 跑全部单元测试；
#   5) 单卡（NPU 0）启动 SGLang 并发一次 /v1/completions，核对插件日志与 scheduler 绑核。
# 只占 NPU 0；不删除常驻容器。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-sglang-serve-new}"
REPO_URL="https://gitcode.com/boostkit/sglang.git"
BRANCH="sglang-v0.5.18-CPU-tuning"
MODEL="${MODEL:-/home/AgentDemo/Qwen/Qwen2.5-0.5B-Instruct}"
WORK=/home/qch/kp-sglang-verify
PORT=31001

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 165 验证已合入的 kpaffinity 插件（SGLang 0.5.18）"
  echo
  set -x

  echo "== 0. 预检 =="
  docker inspect "$CT" >/dev/null 2>&1 || { echo "!! 容器 $CT 不存在"; exit 2; }
  docker exec "$CT" bash -lc 'python3 -c "import sglang;print(\"sglang\", sglang.__version__)"' || true
  if [ -d "$MODEL" ]; then echo "-- model: $MODEL"; else echo "!! 模型目录不存在: $MODEL"; exit 2; fi

  echo
  echo "== 1. 取已合入的分支与补丁 =="
  rm -rf "$WORK"
  mkdir -p "$WORK"
  cd "$WORK"
  git init -q .
  git config user.email verify@local
  git config user.name verify
  GIT_TERMINAL_PROMPT=0 git fetch -q --depth 1 "$REPO_URL" "$BRANCH" || { echo "!! 拉取分支失败"; exit 3; }
  git checkout -q FETCH_HEAD
  git log --oneline -1
  echo "补丁数: $(ls patches/*.patch | wc -l)"
  cp -a patches "$WORK/patches-src"

  echo
  echo "== 2. 容器内重建基线并应用补丁 =="
  docker exec -e WORK="$WORK" "$CT" bash -lc '
    set -e
    W=$WORK
    SRC=/sgl-workspace/sglang
    BASE=$W/base
    rm -rf "$BASE"; mkdir -p "$BASE/python/sglang/srt/plugins"
    cp "$SRC/python/pyproject.toml" "$BASE/python/pyproject_npu.toml"
    # 补丁 0001 会改写 SGLang 自带的插件框架入口，基线必须带上原文件
    cp "$SRC/python/sglang/srt/plugins/__init__.py" "$BASE/python/sglang/srt/plugins/__init__.py"
    cd "$BASE"
    git init -q; git config user.email v@l; git config user.name v
    git add -A; git commit -qm base
    for p in "$W"/patches-src/*.patch; do
      git apply --check "$p"
      git apply "$p"
      echo "applied $(basename "$p")"
    done
  ' || { echo "!! 补丁应用失败"; exit 4; }

  echo
  echo "== 3. 安装插件独立 dist =="
  docker exec -e WORK="$WORK" "$CT" bash -lc '
    set -e
    W=$WORK
    SITE=$W/site
    rm -rf "$SITE"
    python3 - <<'"'"'PY'"'"'
import subprocess, sys
from importlib.metadata import entry_points
eps = [ep for ep in entry_points(group="sglang.srt.plugins") if "kpaffinity" in (ep.name or "")]
for ep in eps:
    print("stale:", ep.name, ep.value, ep.dist.name if ep.dist else None)
for name in sorted({ep.dist.name for ep in eps if ep.dist is not None}):
    print("uninstalling", name)
    subprocess.run([sys.executable, "-m", "pip", "uninstall", "-y", "-q", name], check=False)
PY
    mkdir -p "$SITE/sglang/srt/plugins"
    cp -a "$W/base/python/sglang/srt/plugins/kpaffinity" "$SITE/sglang/srt/plugins/kpaffinity"
    mkdir -p "$SITE/kpaffinity-0.1.0.dist-info"
    printf "Metadata-Version: 2.1\nName: kpaffinity\nVersion: 0.1.0\n" > "$SITE/kpaffinity-0.1.0.dist-info/METADATA"
    printf "[sglang.srt.plugins]\nkpaffinity = sglang.srt.plugins.kpaffinity.sglang_plugin:register\n" > "$SITE/kpaffinity-0.1.0.dist-info/entry_points.txt"
    ls "$SITE/sglang/srt/plugins/kpaffinity" | head -5
  ' || { echo "!! 插件安装失败"; exit 5; }

  echo
  echo "== 4. 单元测试 =="
  docker exec -e WORK="$WORK" "$CT" bash -lc '
    W=$WORK
    cd "$W/base"
    touch test/__init__.py test/srt/__init__.py test/srt/plugins/__init__.py 2>/dev/null
    PYTHONPATH="$W/site:$W/base/python:$W/base" python3 -m unittest discover \
      -s test/srt/plugins/kpaffinity -t "$W/base" 2>&1 | tail -8
  ' || echo "(单测未通过，继续 E2E)"

  echo
  echo "== 5. 单卡启动 SGLang（NPU 0）=="
  docker exec -e WORK="$WORK" -e MODEL="$MODEL" -e PORT="$PORT" "$CT" bash -lc '
    set -e
    W=$WORK
    export PYTHONPATH="$W/site${PYTHONPATH:+:$PYTHONPATH}"
    if ! command -v numactl >/dev/null 2>&1; then export SGLANG_NUMA_BIND_V2=0; fi
    export ASCEND_RT_VISIBLE_DEVICES=0
    nohup env \
      SGLANG_PLUGINS=kpaffinity \
      KUNPENG_AFFINITY_MODE=auto \
      SGLANG_AUTO_NUMA_BIND=1 \
      sglang serve --model-path "$MODEL" --attention-backend ascend \
        --host 127.0.0.1 --port "$PORT" \
        > "$W/serve.log" 2>&1 &
    echo $! > "$W/serve.pid"
    echo pid=$!
  ' || { echo "!! 启动失败"; exit 6; }

  echo "-- 等待服务就绪（最多 600s）--"
  ready=0
  for i in $(seq 1 120); do
    if docker exec -e PORT="$PORT" "$CT" python3 -c "
import os,urllib.request
urllib.request.urlopen('http://127.0.0.1:'+os.environ['PORT']+'/health', timeout=5)
" >/dev/null 2>&1; then ready=1; break; fi
    [ $((i % 12)) -eq 0 ] && echo "[wait $((i*5))s]"
    sleep 5
  done
  if [ "$ready" != "1" ]; then
    echo "!! 服务未就绪"
    docker exec "$CT" bash -lc "tail -40 $WORK/serve.log" 2>/dev/null || true
    exit 7
  fi
  echo "服务已就绪"

  echo
  echo "== 6. 发请求 =="
  docker exec -e PORT="$PORT" "$CT" python3 -c "
import json,os,urllib.request
base='http://127.0.0.1:'+os.environ['PORT']
mid=json.load(urllib.request.urlopen(base+'/v1/models',timeout=10))['data'][0]['id']
p=json.dumps({'model':mid,'prompt':'Hello','max_tokens':8,'temperature':0}).encode()
r=urllib.request.Request(base+'/v1/completions',data=p,headers={'Content-Type':'application/json'})
print(json.dumps(json.load(urllib.request.urlopen(r,timeout=180))['choices'][0])[:200])
" || echo "!! 请求失败"

  echo
  echo "== 7. 插件日志与 scheduler 绑核 =="
  docker exec "$CT" bash -lc "grep -E 'kunpeng-affinity|Applied .* hook|generic NUMA fallback|failed to execute' $WORK/serve.log | tail -20" || true
  docker exec "$CT" bash -lc '
    for pid in $(pgrep -f "^sglang::scheduler" | head -10); do
      echo "pid=$pid $(grep Cpus_allowed_list /proc/$pid/status 2>/dev/null)"
    done
  ' || true

  echo
  echo "### 日志: $OUT"
  echo "### serve.log: $WORK/serve.log"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
