#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。拦截失败，先查 .so 的符号属性：
#   1) aclrt* 符号的绑定类型与可见性（GLOBAL/WEAK/DEFAULT）；
#   2) 是否有符号版本段（versioned symbol 会让 preload 失效）；
#   3) litehost.so 的 NEEDED 依赖；
#   4) 用 LD_DEBUG=bindings 看运行时符号到底绑到了谁。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
LIBDIR=/home/qch/scripts/litehost_ascend
{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 查 litehost.so 的符号属性（只读）"
  L=$LIBDIR/liblitehost.so
  echo
  echo "== 1. 导出符号详情 =="
  readelf -sW "$L" 2>/dev/null | grep -E "aclrtSynchronize" | head -6
  echo
  echo "== 2. 动态符号表 =="
  readelf --dyn-syms -W "$L" 2>/dev/null | grep -E "aclrtSynchronize" | head -6
  echo
  echo "== 3. 版本段 =="
  readelf -V "$L" 2>/dev/null | head -14
  echo
  echo "== 4. 依赖 =="
  readelf -d "$L" 2>/dev/null | grep -E "NEEDED|SONAME"
  echo
  echo "== 5. 运行时绑定（LD_DEBUG=bindings 只看 aclrt）=="
  python3 -c "
import ctypes, os
lib = ctypes.CDLL('libascendcl.so')
" 2>/dev/null
  LD_PRELOAD=$L LD_DEBUG=bindings python3 -c "
import ctypes
acl = ctypes.CDLL('libascendcl.so')
print('bound aclrtSynchronizeStream at', hex(ctypes.cast(acl.aclrtSynchronizeStream, ctypes.c_void_p).value))
" 2>&1 | grep -E "binding file|aclrtSynchronizeStream|bound aclrt" | grep -iE "aclrt|litehost" | head -12
  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
