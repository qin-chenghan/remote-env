#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。为 build_ascend.py 确认 165 容器内的编译条件：
#   1) 容器里有没有 gcc / g++ / cc / c++，版本多少；
#   2) 昇腾头文件与库的确切路径；
#   3) 用一段最小 C++ 代码试编并链接 libascendcl.so 的符号解析，验证可行。
#   只在 /tmp 下写临时文件，不建容器、不改服务。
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
  echo "### script: 165 编译条件确认（只读）"

  echo
  echo "== 1. 编译工具 =="
  docker exec "$CT" bash -lc '
    for t in cc gcc g++ c++ clang make; do
      p=$(command -v $t 2>/dev/null); v=""
      [ -n "$p" ] && v=$($t --version 2>/dev/null | head -1 | cut -c1-60)
      printf "  %-8s %s  %s\n" "$t" "${p:-（无）}" "$v"
    done' 2>&1

  echo
  echo "== 2. 昇腾头文件与库 =="
  docker exec "$CT" bash -lc '
    echo "  头文件:"
    ls /usr/local/Ascend/cann-9.1.0/aarch64-linux/include/acl/acl_rt.h 2>/dev/null
    ls -d /usr/local/Ascend/ascend-toolkit/latest/aarch64-linux/include 2>/dev/null
    echo "  库:"
    ls /usr/local/Ascend/cann-9.1.0/aarch64-linux/devlib/libascendcl.so 2>/dev/null
    ls /usr/local/Ascend/ascend-toolkit/latest/aarch64-linux/lib64/libascendcl.so 2>/dev/null' 2>&1

  echo
  echo "== 3. 最小样例：编译并声明三处同步符号 =="
  docker exec "$CT" bash -lc '
    D=/tmp/lhbuild; rm -rf $D; mkdir -p $D; cd $D
    INC=/usr/local/Ascend/cann-9.1.0/aarch64-linux/include
    LIB=/usr/local/Ascend/cann-9.1.0/aarch64-linux/devlib
    cat > t.cpp <<CPP
#include "$INC/acl/acl_rt.h"
#include <cstdio>
extern "C" int probe(aclrtStream s){ return (int)::aclrtSynchronizeStream(s); }
extern "C" int probe_ev(aclrtEvent e){ return (int)::aclrtSynchronizeEvent(e); }
extern "C" int probe_dev(void){ return (int)::aclrtSynchronizeDevice(); }
int main(){ std::printf("ok\n"); return 0; }
CPP
    echo "-- 试编（不链接）--"
    c++ -c -O2 -I "$INC" t.cpp -o t.o && echo "COMPILE_OK" || echo "COMPILE_FAIL"
    echo "-- 生成的符号 --"
    [ -f t.o ] && nm -C t.o | grep -E "aclrtSynchronize" | head -6
    echo "-- 链接探测（找出符号来源库）--"
    ldd $LIB/libascendcl.so 2>/dev/null | head -5
  ' 2>&1 | tail -25

  echo
  echo "### 完成：只读。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
