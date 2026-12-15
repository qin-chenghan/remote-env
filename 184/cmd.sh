#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 g30061491 的 G1 构建目录（32 实际使用的 PGO 方案）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

B=/home/g30061491/cpy311_vllm_pgo/build

{
    echo "### server: $SERVER"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：查 G1 构建目录（32 的 PGO 来源）"

    echo
    echo "===== 1. build 目录结构 ====="
    ls -la "$B" 2>/dev/null | head -15

    echo
    echo "===== 2. 那个具体构建目录 ====="
    G1="$B/G1/20261020T032332Z_93f44857"
    ls -la "$G1" 2>/dev/null | head -20
    echo "-- 大小 --"
    du -sh "$G1" 2>/dev/null

    echo
    echo "===== 3. 构建脚本（.sh / .py）====="
    find "$G1" -maxdepth 2 \( -name '*.sh' -o -name '*.py' -o -name '*.json' \) 2>/dev/null | head -25

    echo
    echo "===== 4. 构建日志 ====="
    find "$G1" -maxdepth 2 \( -name '*.log' -o -name '*build*' -o -name '*config*' \) 2>/dev/null | head -15

    echo
    echo "===== 5. 执行的主脚本内容 ====="
    for f in $(find "$G1" -maxdepth 1 -name '*.sh' 2>/dev/null | head -3); do
        echo "--- $f ($(wc -l < "$f") 行) ---"
        head -60 "$f"
        echo "..."
    done

    echo
    echo "===== 6. source 目录（是否还是原始源码）====="
    ls -la "$G1/source/Python-3.11.6" 2>/dev/null | head -10

    echo
    echo "===== 7. 是否有 build 完成后的安装目录 ====="
    find "$B" -maxdepth 2 -name 'install*' -o -maxdepth 2 -name 'prefix*' 2>/dev/null | head -8
    ls -la /home/g30061491/cpy311_vllm_pgo/install/ 2>/dev/null | head -15

    echo
    echo "===== 8. groups / experiment.json（构建参数）====="
    cat /home/g30061491/cpy311_vllm_pgo/experiment.json 2>/dev/null | head -40
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
