#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(清理) + 只读**。查 /home/qch 下遗留垃圾；把 pgo 构建脚本挪到 /home/qch/scripts/pgo-build/；看 G1 是否还在跑。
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
  echo "### 写入：清理 /home/qch 下遗留脚本（挪 pgo-build 到 scripts/，看别的垃圾）"

  echo
  echo "===== 1. /home/qch 顶层清单 ====="
  ls -la /home/qch/ 2>/dev/null | head -40

  echo
  echo "===== 2. /home/qch/env ====="
  ls -la /home/qch/env/ 2>/dev/null | head -40

  echo
  echo "===== 3. 我留下的散落文件（pgo_g1_build.sh / *.log 等）====="
  ls -la /home/qch/pgo_g1_build.sh /home/qch/pgo_g1_build.log /home/qch/tmp_*.tgz /home/qch/*.tgz /home/qch/*.log 2>/dev/null

  echo
  echo "===== 4. G1 构建是否还在跑 ====="
  docker exec "$CT" bash -lc "pgrep -af 'pgo_g1_build|configure|make|gcc' | grep -v pgrep | head -5" 2>&1
  echo "-- 构建日志尾 --"; tail -8 /home/qch/pgo_g1_build.log 2>/dev/null
  echo "-- 产物 --"; docker exec "$CT" bash -lc 'ls -l /opt/cpython-vllm/G1/bin/python3.11 /opt/cpython-vllm/G1/lib/libpython3.11.so.1.0 2>/dev/null || echo "G1 未装好"'

  echo
  echo "===== 5. 整理：建 /home/qch/scripts/pgo-build/ 并挪入 pgo 构建脚本 ====="
  mkdir -p /home/qch/scripts/pgo-build
  if [ -f /home/qch/pgo_g1_build.sh ]; then
    mv /home/qch/pgo_g1_build.sh /home/qch/scripts/pgo-build/pgo_g1_build.sh
    echo "moved pgo_g1_build.sh -> /home/qch/scripts/pgo-build/"
  fi
  ls -la /home/qch/scripts/pgo-build/ 2>/dev/null

  echo
  echo "===== 6. 看 /home/qch 下还有没有别的散落垃圾（tmp_/test_/logs 等）====="
  ls -la /home/qch/ 2>/dev/null | grep -vE '^total|^d.* \.$|^d.* \.\.$' | grep -E 'tmp_|test_|\.tgz|\.log|\.zip|\.tar|\.tmp' | head -20
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
