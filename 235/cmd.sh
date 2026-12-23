#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。查看 V1 make 进度与产物。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PGO=/home/qch/pgo
PREFIX=/home/qch/opt/cpython-vllm/V1

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：V1 make 进度"
  echo

  echo "===== 1. 进程 ====="
  docker exec $CT bash -lc "ps -eo pid,cmd | grep -E 'make -j|collect2|cc1|pgo_v1' | grep -v grep | head -4" || echo "无进程（可能已结束）"

  echo
  echo "===== 2. 续跑日志 ====="
  docker exec $CT bash -lc "tail -20 $PGO/pgo_v1_build2.log 2>/dev/null"

  echo
  echo "===== 3. make/install 日志尾 ====="
  docker exec $CT bash -lc "tail -3 $PGO/v1_make.log 2>/dev/null; echo ---; tail -3 $PGO/v1_install.log 2>/dev/null"

  echo
  echo "===== 4. 产物与符号 ====="
  docker exec $CT bash -lc "
    ls -la $PREFIX/bin/python3.11 $PREFIX/lib/libpython3.11.so.1.0 2>/dev/null || echo 'V1 未装好'
    if [ -x $PREFIX/bin/python3.11 ]; then
      $PREFIX/bin/python3.11 -V
      $PREFIX/bin/python3.11 -c 'import sysconfig; print(\"CFLAGS_NODIST:\", sysconfig.get_config_var(\"PY_CFLAGS_NODIST\"))'
      nm -D $PREFIX/lib/libpython3.11.so.1.0 2>/dev/null | grep -E '_PyPGO_' || echo 'no _PyPGO_ (good)'
    fi
  " 2>&1 | tail -10

  echo
  echo "### 完成：V1 make 进度"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
