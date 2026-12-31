#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。根因：终端里 set_proxy.sh 的 http_proxy + no_proxy=127.0.0.*（通配符）
#   在 Python/aiohttp 里不被识别 → vLLM bench 把发往 127.0.0.1:8848 的请求走代理 → 全 reset。
#   修复：CLEAN 里 unset 所有 proxy 变量。现在后台重跑 Qwen maxbs（setsid），并做一次 4 并发小验证。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：去代理重跑 Qwen maxbs"
  echo

  echo "===== 0. 验证代理假设 ====="
  echo "env: http_proxy=${http_proxy:-<unset>} no_proxy=${no_proxy:-<unset>}"
  /home/qch/venv-vllm/bin/python - <<'PY' 2>&1 | tail -5
import os, urllib.request
print("no_proxy=", os.environ.get("no_proxy"))
print("proxy_bypass('127.0.0.1')=", urllib.request.proxy_bypass("127.0.0.1"))
print("getproxies http=", urllib.request.getproxies().get("http"))
PY
  echo

  echo "===== 1. 清残留 ====="
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs|qwen_conc|qwen_http' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 2. setsid 后台重跑 qwen maxbs ====="
  mkdir -p /home/qch/qwen_maxbs
  rm -f /home/qch/qwen_maxbs/done
  setsid nohup env PORT=8848 bash "$DIR/scripts/qwen_maxbs_128.sh" > /home/qch/qwen_maxbs/run.log 2>&1 < /dev/null &
  echo $! > /home/qch/qwen_maxbs/run.pid
  disown 2>/dev/null || true
  echo "started pid=$(cat /home/qch/qwen_maxbs/run.pid)"
  sleep 10
  pgrep -af 'qwen_maxbs_128|vllm.entrypoints' | grep -v pgrep | head -3 || echo "(无进程)"
  tail -4 /home/qch/qwen_maxbs/run.log
  echo
  echo "### 完成：重跑去代理已启动（用 monitor_qwen_maxbs.sh 监控）"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
