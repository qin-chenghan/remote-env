#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。查完整 python3-devel rpm 里 pyconfig*.h 在哪（openEuler 可能命名/位置不同），
#   也看系统有没有别的 pyconfig 头（/usr/include 下）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DEVEL_ROOT=/home/qch/python3-devel-root
RPM_LOCAL="$DEVEL_ROOT/python3-devel-3.11.6-20.oe2403sp3.aarch64.rpm"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：找 pyconfig 头文件"
  echo

  echo "===== 1. rpm 内文件列表（含 python3.11/*.h）====="
  rpm -qlp "$RPM_LOCAL" 2>/dev/null | grep -iE 'pyconfig|python3\.11/' | head -40
  echo "-- rpm 内所有 pyconfig 相关 --"
  rpm -qlp "$RPM_LOCAL" 2>/dev/null | grep -iE 'pyconfig' | head -20
  echo "-- rpm 内 .h 数量 --"
  rpm -qlp "$RPM_LOCAL" 2>/dev/null | grep -c '\.h$'
  echo

  echo "===== 2. 解包出的目录结构 ====="
  ls -la "$DEVEL_ROOT/usr/include/python3.11/" 2>/dev/null | tail -25
  find "$DEVEL_ROOT" -iname '*pyconfig*' 2>/dev/null | head -10
  echo

  echo "===== 3. 系统里已有 pyconfig / Python.h ？====="
  ls -la /usr/include/python3.11/ 2>/dev/null | head -20 || echo "(/usr/include/python3.11 不存在)"
  find /usr/include -maxdepth 3 -iname '*pyconfig*' 2>/dev/null | head -5
  find / -xdev -maxdepth 6 -name 'pyconfig*.h' 2>/dev/null | head -10
  echo

  echo "===== 4. Python.h 开头 40 行（看它 include 什么）====="
  sed -n 1,45p "$DEVEL_ROOT/usr/include/python3.11/Python.h" 2>/dev/null

  echo
  echo "### 完成：找 pyconfig 头"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
