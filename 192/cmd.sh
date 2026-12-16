#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。测 192 到 gitcode 的连通性；看 /home/qch/plugins 是否已存在。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：gitcode 连通性 + plugins 目录"

  echo
  echo "===== 1. /home/qch/plugins 是否已存在 ====="
  ls -ld /home/qch/plugins /home/qch/scripts/plugins 2>&1
  ls -la /home/qch/ 2>/dev/null | head -25

  echo
  echo "===== 2. git 可用性 ====="
  command -v git && git --version 2>&1 | head -1
  ls -d /home/qch/*git* /home/*git* 2>/dev/null | head

  echo
  echo "===== 3. 直连 gitcode.com ==="
  timeout 8 curl -sI --max-time 6 https://gitcode.com 2>&1 | head -3 || echo "直连失败"
  echo "-- 代理 --"
  (source /home/qch/env/set_proxy.sh 2>/dev/null; timeout 15 curl -sI --max-time 12 https://gitcode.com 2>&1 | head -3) || echo "代理失败"

  echo
  echo "===== 4. 仓库是否可匿名访问（裸 git ls-remote）====="
  timeout 20 git ls-remote https://gitcode.com/zhaolangchen1-beep/vllm-dev.git 2>&1 | head -5 || echo "ls-remote 失败(可能需代理/令牌)"

  echo
  echo "===== 5. 代理下 ls-remote ====="
  (source /home/qch/env/set_proxy.sh 2>/dev/null; timeout 25 git ls-remote https://gitcode.com/zhaolangchen1-beep/vllm-dev.git 2>&1 | head -5) || echo "代理 ls-remote 失败"

  echo
  echo "===== 6. 容器内(proxy) ====="
  docker exec corex5-py311 bash -lc 'source /home/qch/env/set_proxy.sh 2>/dev/null; timeout 12 curl -sI --max-time 10 https://gitcode.com 2>&1 | head -3' 2>&1 | head -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
