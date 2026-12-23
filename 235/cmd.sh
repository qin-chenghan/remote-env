#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。PGO 第 1 步：解 CPython 3.11.6 源码到 /home/qch/pgo，后台构建 G1（插桩 + LTO）。
# 背景：base 9 case 已跑完；opt 需要独立 PGO venv，不动 base 的 corex311。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
PGO=/home/qch/pgo
SRC="$DIR/pgo"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：PGO 第 1 步 G1（插桩 + LTO）构建"
  echo

  echo "===== 1. 环境检查 ====="
  docker exec $CT bash -lc '
    gcc -dumpfullversion 2>/dev/null; gcc -dumpmachine 2>/dev/null
    ls /usr/lib/gcc/*/*/include/gcov.h 2>/dev/null | head -2
    which gcc-ar gcc-ranlib gcov-tool 2>/dev/null
    nproc
  ' 2>&1 | head -10
  echo "-- CPython 源 tarball --"
  ls -la /home/z00992651/Python-3.11.6.tar.xz 2>/dev/null || echo "无 /home/z00992651/Python-3.11.6.tar.xz"
  ls -la /home/qch/pgo/Python-3.11.6.tar.xz 2>/dev/null || true

  echo
  echo "===== 2. 部署 PGO 构建脚本 ====="
  mkdir -p $PGO
  cp -f "$SRC/pgo_g1_build.sh" "$SRC/pgo_v1_build.sh" "$PGO/"
  chmod +x $PGO/pgo_*.sh
  ls -la $PGO/pgo_*.sh
  bash -n $PGO/pgo_g1_build.sh && echo "g1 syntax OK"
  bash -n $PGO/pgo_v1_build.sh && echo "v1 syntax OK"

  echo
  echo "===== 3. 解 CPython 源到 $PGO ====="
  if [[ ! -d "$PGO/Python-3.11.6" ]]; then
    cp -f /home/z00992651/Python-3.11.6.tar.xz "$PGO/" 2>/dev/null || true
    docker exec $CT bash -lc "cd $PGO && tar xf Python-3.11.6.tar.xz && ls -d Python-3.11.6"
  else
    echo "Python-3.11.6 已存在"
  fi

  echo
  echo "===== 4. 后台启动 G1 构建（make -j 用容器 nproc/2 避免抢占） ====="
  docker exec -d $CT bash -lc "
    export JOBS=\$(nproc)
    nohup bash $PGO/pgo_g1_build.sh > $PGO/pgo_g1_build.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  docker exec $CT bash -lc "pgrep -af 'configure|make|gcc|pgo_g1' | head -5"
  echo "-- 日志头 --"
  docker exec $CT bash -lc "tail -15 $PGO/pgo_g1_build.log 2>/dev/null"

  echo
  echo "### 完成：PGO G1 已后台启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
