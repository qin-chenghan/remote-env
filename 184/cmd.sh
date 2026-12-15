#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。找 _PyPGO_Reset/_PyPGO_Dump 的 C 实现源码。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

S3=/home/g30061491/cpy311_vllm_pgo_s3b_v2_manifestfix
Z=/home/z00992651/opt/build-python311.S6OHdm/Python-3.11.6

{
    echo "### server: $SERVER"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：找 _PyPGO_* 的 C 实现"

    echo
    echo "===== 1. API_ADAPTER.patch 全文 ====="
    wc -l "$S3/API_ADAPTER.patch" 2>/dev/null
    cat "$S3/API_ADAPTER.patch" 2>/dev/null

    echo
    echo "===== 2. 构建树里搜 _PyPGO ====="
    grep -rln "_PyPGO_Reset\|_PyPGO_Dump\|_PyPGO_BridgeVersion" "$Z" --include="*.c" --include="*.h" --include="*.py" 2>/dev/null | head -10

    echo
    echo "===== 3. libpython3.11.so 里的符号 ====="
    nm -D "$Z/libpython3.11.so" 2>/dev/null | grep -i "_PyPGO" | head -10
    echo "-- 用 strings 兜底 --"
    strings "$Z/libpython3.11.so" 2>/dev/null | grep -i "pgo-bridge\|_PyPGO" | head -5

    echo
    echo "===== 4. 构建树里新增/修改的 C 文件（与官方 3.11.6 不同）====="
    find "$Z" -maxdepth 2 -name "*.c" -newermt "2026-12-01" 2>/dev/null | head -20
    echo "-- 找带 pgo/gcov/bridge 名字的 --"
    find "$Z" -maxdepth 3 \( -name "*pgo*" -o -name "*bridge*" -o -name "*gcov*" \) 2>/dev/null | head -10

    echo
    echo "===== 5. Makefile 里 LIBRARY_OBJS / 链接项 ====="
    grep -nE "LIBRARY_OBJS|gcov|pgo|bridge" "$Z/Makefile" 2>/dev/null | head -15

    echo
    echo "===== 6. Modules 或 Python 目录下单列的文件 ====="
    ls -la "$Z/Python/" 2>/dev/null | grep -iE "pgo|bridge|gcov" | head -5
    ls -la "$Z/Modules/" 2>/dev/null | grep -iE "pgo|bridge|gcov" | head -5

    echo
    echo "===== 7. z 的 python-3.11.6 安装产物里有没有头文件暴露接口 ====="
    grep -rn "_PyPGO" /home/z00992651/opt/python-3.11.6/include/ 2>/dev/null | head -10

    echo
    echo "===== 8. s3b_v2 的 DESIGN_AND_SOURCES.md ====="
    cat "$S3/DESIGN_AND_SOURCES.md" 2>/dev/null | head -60
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
