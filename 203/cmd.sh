#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。203 V1 反馈编译（前台，最多 900s）：-fprofile-use + LTO。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
PGO=/home/qch/pgo
PREFIX=/home/qch/opt/cpython-vllm/V1

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：203 V1 反馈编译（前台）"
  echo

  echo "===== 1. 采集产物与脚本确认 ====="
  $DOLD exec $CT bash -lc "
    echo \"gcda count: \$(find $PGO/prof/gcda -name '*.gcda' 2>/dev/null | wc -l)\"
    find $PGO/prof/gcda -name 'ceval.gcda' 2>/dev/null | head -1
    grep -n 'cd \"\\\$OBJ\"' $PGO/pgo_v1_build.sh
  "

  echo
  echo "===== 2. 前台运行 V1 构建（最多 900s） ====="
  timeout 900 $DOLD exec $CT bash -lc "
    export JOBS=\$(nproc)
    bash $PGO/pgo_v1_build.sh
  " 2>&1 | tail -30
  echo "v1_rc=${PIPESTATUS[0]}"

  echo
  echo "===== 3. V1 产物与符号 ====="
  $DOLD exec $CT bash -lc "
    ls -la $PREFIX/bin/python3.11 $PREFIX/lib/libpython3.11.so.1.0 2>/dev/null || echo 'V1 未装好'
    if [ -x $PREFIX/bin/python3.11 ]; then
      $PREFIX/bin/python3.11 -V
      $PREFIX/bin/python3.11 -c 'import sysconfig; print(\"CFLAGS_NODIST:\", sysconfig.get_config_var(\"PY_CFLAGS_NODIST\"))'
      nm -D $PREFIX/lib/libpython3.11.so.1.0 2>/dev/null | grep -E '_PyPGO_' || echo 'no _PyPGO_ (good)'
    fi
  " 2>&1 | tail -10

  echo
  echo "### 完成：203 V1 反馈编译"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
