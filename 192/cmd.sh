#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 apt 卡点：apt 源 / 是否用代理 / 缺的 5 个包。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：apt 卡点诊断"

  echo
  echo "===== 1. apt 进程还在? ====="
  docker exec "$CT" bash -lc "ps -eo pid,etime,stat,args | grep -E 'apt|dpkg|install_in_container' | grep -v grep | head"

  echo
  echo "===== 2. 日志尾（有无推进）====="
  docker exec "$CT" bash -lc "tail -15 /home/qch/env/install_corex311.log"

  echo
  echo "===== 3. apt 源配置 ====="
  docker exec "$CT" bash -lc "cat /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null | head -20; cat /etc/apt/apt.conf.d/*proxy* 2>/dev/null | head"

  echo
  echo "===== 4. 缺哪 5 个编译依赖 ====="
  docker exec "$CT" bash -lc '
    for p in build-essential pkg-config ca-certificates curl xz-utils zlib1g-dev libssl-dev libbz2-dev libreadline-dev libsqlite3-dev libffi-dev liblzma-dev libncurses-dev libgdbm-dev libgdbm-compat-dev uuid-dev git cmake ninja-build; do
      s=$(dpkg-query -W -f="${db:Status-Status}" "$p" 2>/dev/null || echo missing)
      [ "$s" != installed ] && echo "MISSING: $p"
    done
  '

  echo
  echo "===== 5. 容器内 apt 代理测试（显式传 proxy）====="
  docker exec "$CT" bash -lc '
    export http_proxy=http://141.1.20.184:3129 https_proxy=http://141.1.20.184:3129
    timeout 25 apt-get -o Acquire::http::Timeout=8 -o Acquire::https::Timeout=8 -o Acquire::http::Proxy=http://141.1.20.184:3129 -o Acquire::https::Proxy=http://141.1.20.184:3129 update -qq 2>&1 | tail -5
    echo "update rc=$?"
  ' 2>&1 | tail -8
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
