#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。诊断 192 拉 gitcode 为何失败（抓 stderr）+ 试 archive/API 下载。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TAG=host-opt-validation-r14-arm64-py311-20261112
REPO=https://gitcode.com/zhaolangchen1-beep/vllm-dev.git

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：gitcode 拉取失败诊断"

  echo
  echo "===== 1. 直连 ls-remote（抓 stderr，5s 超时）====="
  timeout 10 git -c http.connectTimeout=5 ls-remote "$REPO" 2>&1 | head -8
  echo "rc=$?"

  echo
  echo "===== 2. 代理 ls-remote（抓 stderr）====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    echo "http_proxy=$http_proxy https_proxy=$https_proxy"
    echo "-- git config proxy --"; git config --global --get http.proxy 2>/dev/null; git config --global --get https.proxy 2>/dev/null
    timeout 20 git ls-remote "$REPO" 2>&1 | head -8
    echo "rc=$?"
  )

  echo
  echo "===== 3. 代理 + curl 访问 web/archive ====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    echo "-- HEAD tag page --"
    timeout 15 curl -sSI --max-time 12 "https://gitcode.com/zhaolangchen1-beep/vllm-dev/tags" 2>&1 | head -5
    echo "-- HEAD archive --"
    timeout 15 curl -sSI --max-time 12 "https://gitcode.com/zhaolangchen1-beep/vllm-dev/archive/refs/tags/$TAG.tar.gz" 2>&1 | head -8
  )

  echo
  echo "===== 4. API（无令牌 / 有令牌？）====="
  (
    source /home/qch/env/set_proxy.sh 2>/dev/null
    echo "-- api tags --"
    timeout 15 curl -sS --max-time 12 "https://api.gitcode.com/api/v5/repos/zhaolangchen1-beep/vllm-dev/tags?per_page=5" 2>&1 | head -c 400; echo
    echo "-- api repo info --"
    timeout 15 curl -sS --max-time 12 "https://api.gitcode.com/api/v5/repos/zhaolangchen1-beep/vllm-dev" 2>&1 | head -c 300; echo
  )

  echo
  echo "===== 5. 有没有现成令牌/凭据在 192 ====="
  ls -la ~/.git-credentials ~/.netrc ~/.ssh/id_* 2>/dev/null | head
  git config --global --list 2>/dev/null | grep -iE 'credential|gitcode|url' | head

  echo
  echo "===== 6. DNS 解析 ====="
  getent hosts gitcode.com api.gitcode.com 2>&1 | head -5
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
