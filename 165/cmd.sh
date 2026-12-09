#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。为 litehost 增加昇腾支持，先摸清昇腾的同步接口：
#   1) acl_rt.h 里所有 *Synchronize* 的函数声明与参数个数；
#   2) libascendcl.so 里实际导出的同步符号；
#   3) 确认哪些是我们要拦的（流/事件/设备同步）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 昇腾同步接口摸底（只读）"

  echo
  echo "== 1. ACL runtime 头文件位置 =="
  docker exec "$CT" bash -lc '
    for p in /usr/local/Ascend/ascend-toolkit/latest /usr/local/Ascend/cann-9.1.0; do
      [ -d "$p" ] && find "$p" -maxdepth 3 -name "acl_rt.h" -o -maxdepth 3 -name "acl_base.h" 2>/dev/null | head -5
    done
    echo "-- include 目录 --"
    ls -d /usr/local/Ascend/ascend-toolkit/latest/*/include 2>/dev/null | head -5
  ' 2>&1 | head -20

  echo
  echo "== 2. 头文件里的同步函数声明 =="
  docker exec "$CT" bash -lc '
    H=$(find /usr/local/Ascend -maxdepth 6 -name "acl_rt.h" 2>/dev/null | head -1)
    echo "头文件: $H"
    [ -n "$H" ] && grep -nE "Synchronize" "$H" | grep -E "aclrtSynchronizeStream|aclrtSynchronizeEvent|aclrtSynchronizeStreamWithTimeout|aclrtSynchronizeDevice" | head -12
  ' 2>&1 | head -20

  echo
  echo "== 3. libascendcl.so 导出的同步符号 =="
  docker exec "$CT" bash -lc '
    L=$(find /usr/local/Ascend -maxdepth 6 -name "libascendcl.so" 2>/dev/null | head -1)
    echo "库: $L"
    [ -n "$L" ] && nm -D --defined-only "$L" 2>/dev/null | grep -iE "Synchronize" | head -20
  ' 2>&1 | head -25

  echo
  echo "== 4. 头文件里这些函数的参数（看 arity）=="
  docker exec "$CT" bash -lc '
    H=$(find /usr/local/Ascend -maxdepth 6 -name "acl_rt.h" 2>/dev/null | head -1)
    [ -n "$H" ] && grep -A3 "aclrtResult aclrtSynchronizeStream(" "$H" | head -8
    [ -n "$H" ] && grep -A3 "aclrtResult aclrtSynchronizeEvent(" "$H" | head -8
    [ -n "$H" ] && grep -A3 "aclrtResult aclrtSynchronizeDevice(" "$H" | head -8
  ' 2>&1 | head -30

  echo
  echo "### 完成：只读。请 push 回本仓，日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
