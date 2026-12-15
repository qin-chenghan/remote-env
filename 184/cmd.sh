#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 G1 的 PGO 类型（default 还是 vllm）+ 完整构建流程。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

G=/home/g30061491/cpy311_vllm_pgo
G1=$G/build/G1/20261020T032332Z_93f44857

{
    echo "### server: $SERVER"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：确认 G1 的 PGO 类型与完整构建参数"

    echo
    echo "===== 1. experiment.json 完整内容 ====="
    cat "$G/experiment.json" 2>/dev/null

    echo
    echo "===== 2. latest_step*.json 里的 G1 记录 ====="
    for f in "$G"/latest_*.json; do
        echo "--- $(basename "$f") ---"
        cat "$f" 2>/dev/null
        echo
    done

    echo
    echo "===== 3. G1 的 config.log 里 configure 参数 ====="
    grep -m2 '^\s*\$ ./configure' "$G1/obj/config.log" 2>/dev/null
    echo "-- CFLAGS/LDFLAGS 关键项 --"
    grep -E '^CFLAGS=|^LDFLAGS=|profile-generate|profile-use' "$G1/obj/config.log" 2>/dev/null | head -10

    echo
    echo "===== 4. G1 的 Makefile PGO 参数 ====="
    grep -E "^CFLAGS_NODIST|^LDFLAGS_NODIST|^PROFILE_TASK|^CONFIGURE_CFLAGS_NODIST" "$G1/obj/Makefile" 2>/dev/null | head -8

    echo
    echo "===== 5. control 目录（构建控制记录）====="
    ls -la "$G1/control/" 2>/dev/null | head -10
    for f in "$G1"/control/*.json; do
        [ -f "$f" ] || continue
        echo "--- $(basename "$f") ---"
        head -25 "$f"
        echo
    done

    echo
    echo "===== 6. G1 安装产物 ====="
    ls -la "$G/install/G1/" 2>/dev/null | head -10
    find "$G/install/G1" -maxdepth 2 -name "python3" 2>/dev/null | head -3

    echo
    echo "===== 7. stage 里是否有构建驱动脚本 ====="
    ls "$G"/stage*/ 2>/dev/null | head -20
    find "$G" -maxdepth 2 -name "stage*.py" -o -maxdepth 2 -name "*.sh" 2>/dev/null | head -10

    echo
    echo "===== 8. 32 的 libpython 与 G1 产物是否同一文件 ====="
    ls -l "$G/install/G1/lib/libpython3.11.so"* 2>/dev/null
    echo "-- 对应 32 的 --"
    echo "  /opt/cpython-vllm/v1/lib/libpython3.11.so -> 见先前检查"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
