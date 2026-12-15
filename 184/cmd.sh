#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。深挖 184 上的 PGO 构建目录与 pgo_runtime/pgo_api 脚本。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

Z=/home/z00992651/opt/build-python311.S6OHdm/Python-3.11.6
G=/home/g30061491/cpy311_vllm_pgo_s3b_v2_manifestfix

{
    echo "### server: $SERVER"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：不写任何文件。"

    echo
    echo "===== 1. z 的构建目录结构 ====="
    ls -la "$Z" 2>/dev/null | head -20
    echo "-- 大小 --"
    du -sh "$Z" 2>/dev/null

    echo
    echo "===== 2. 是否已编译（有无 python 可执行与 .so）====="
    ls -la "$Z/python" "$Z/libpython3.11.so"* 2>/dev/null | head -5
    [ -x "$Z/python" ] && "$Z/python" -V 2>&1

    echo
    echo "===== 3. 配置痕迹：Makefile 里的 PGO/LTO 参数 ====="
    grep -E "^CFLAGS_NODIST|^LDFLAGS_NODIST|^CONFIGURE_CFLAGS|^PY_CFLAGS" "$Z/Makefile" 2>/dev/null | head -8

    echo
    echo "===== 4. configure 的实际参数（config.log 或 Makefile）====="
    grep -m1 "configure.*--" "$Z/config.log" 2>/dev/null | head -2
    grep -oE '\-\-[a-z-]+(=|$)[^ ]*' "$Z/config.log" 2>/dev/null | sort -u | head -20

    echo
    echo "===== 5. gcov_bridge 在源码树里吗 ====="
    find "$Z" -maxdepth 2 -name '*gcov_bridge*' -o -maxdepth 2 -name '*gcov*' 2>/dev/null | head -10
    echo "-- LIBRARY_OBJS 是否含 gcov_bridge --"
    grep -n "gcov_bridge" "$Z/Makefile" 2>/dev/null | head -5

    echo
    echo "===== 6. .gcda 数量与覆盖范围 ====="
    find "$Z" -name '*.gcda' 2>/dev/null | wc -l
    find "$Z" -name '*.gcda' 2>/dev/null | awk -F/ '{print $(NF-1)}' | sort | uniq -c | sort -rn | head -10

    echo
    echo "===== 7. pgo_runtime.py 是什么 ====="
    wc -l "$G/pgo_runtime.py" "$G/pgo_api.py" 2>/dev/null
    head -40 "$G/pgo_runtime.py" 2>/dev/null

    echo
    echo "===== 8. pgo_api.py 里是否含 Reset/Dump ====="
    grep -nE "reset|dump|gcov|profile" "$G/pgo_api.py" 2>/dev/null | head -15

    echo
    echo "===== 9. g30061491 目录下有什么（构建脚本/文档）====="
    ls -la /home/g30061491/ 2>/dev/null | head -20

    echo
    echo "===== 10. qch 的 pgo-doctor.py ====="
    head -30 /home/qch/scripts/pgo-doctor.py 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
