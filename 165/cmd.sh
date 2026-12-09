#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（重编 .so；重启 vLLM 服务验证）。
#   上一轮证明 ctypes 的 dlsym 路径天生绕过 LD_PRELOAD，测不出真实情况。
#   改成真实场景验证：带 LD_PRELOAD 起 vLLM，跑一个请求，看 lh_sync_enter 是否被调用。
#   litehost.c 已加 LITEHOST_DEBUG 开关，置 1 时每次 enter 往 stderr 打一行。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
CANNR="${CANNR:-/usr/local/Ascend/cann-9.1.0}"
DEST=/home/qch/scripts/litehost_ascend
TGZ="$DIR/pkg/litehost_ascend_src.tgz"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 重编带调试输出的 litehost，验证真实拦截"

  echo
  echo "== 1. 更新源码并重编 =="
  mkdir -p "$DEST"; tar xzf "$TGZ" -C "$DEST"
  docker exec "$CT" bash -lc "cd $DEST && python3 build_ascend.py --cann-root $CANNR --out $DEST/liblitehost.so" 2>&1 | tail -6
  ls -la "$DEST/liblitehost.so"

  echo
  echo "== 2. 停旧服务 =="
  docker exec "$CT" bash -lc 'pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null; sleep 5; ps -ef | grep -c "[v]llm.entrypoints"' 2>&1 | tail -2

  echo
  echo "== 3. 带 LD_PRELOAD 起服务（LITEHOST_DEBUG=1）=="
  docker exec -d "$CT" bash -lc "
    source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
    export LD_PRELOAD=$DEST/liblitehost.so
    export LITEHOST_DEBUG=1
    bash /home/qch/tools/remote-env/165/pmu/run_vllm.sh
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
  echo "== 4. 启动日志里 litehost 相关 =="
  docker exec "$CT" bash -lc "grep -iE 'litehost|missing RTLD|preload' /home/qch/vllm_serve.log | head -12" 2>&1

  echo
  echo "== 5. 发一个小请求 =="
  docker exec "$CT" bash -lc "
python3 -m vllm.entrypoints.cli.main bench serve --backend vllm \
  --num-prompts 4 --num-warmups 2 --max-concurrency 2 \
  --dataset-name random --random-input-len 128 --random-output-len 32 \
  --host 127.0.0.1 --port 8848 --model /model/Qwen/Qwen3-32B-W8A8 --trust-remote-code \
  --ignore-eos --temperature 0 --seed 42 2>&1 | tail -6
" 2>&1 | tail -8

  echo
  echo "== 6. 服务日志里 lh-dbg 的出现情况 =="
  docker exec "$CT" bash -lc "grep -c '\[lh-dbg\]' /home/qch/vllm_serve.log 2>/dev/null || echo 0" 2>&1
  echo "-- 样例 --"
  docker exec "$CT" bash -lc "grep -m6 '\[lh-dbg\]' /home/qch/vllm_serve.log 2>/dev/null" 2>&1

  echo
  echo "### 完成。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
