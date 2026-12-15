#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。找 g30061491 的 PGO 构建脚本（两套 venv 并存模式）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

G=/home/g30061491/cpy311_vllm_pgo

{
    echo "### server: $SERVER"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：找 PGO 构建脚本与两套 venv 的具体做法"

    echo
    echo "===== 1. g30061491/cpy311_vllm_pgo 顶层 ====="
    ls -la "$G" 2>/dev/null | head -30

    echo
    echo "===== 2. 目录里所有 .sh / Makefile / README ====="
    find "$G" -maxdepth 2 \( -name '*.sh' -o -name 'Makefile' -o -name 'README*' -o -name '*.md' \) 2>/dev/null | head -25

    echo
    echo "===== 3. 是否有构建/安装脚本 ====="
    for f in $(find "$G" -maxdepth 2 -name '*.sh' 2>/dev/null | head -12); do
        echo "--- $f ($(wc -l < "$f" 2>/dev/null) 行) ---"
        head -15 "$f" 2>/dev/null
        echo
    done

    echo
    echo "===== 4. 最近的 tag 目录里有什么（s3b_v2_manifestfix）====="
    ls -la /home/g30061491/cpy311_vllm_pgo_s3b_v2_manifestfix/ 2>/dev/null | head -20

    echo
    echo "===== 5. s3b_v2 里的全部 py 文件 ====="
    find /home/g30061491/cpy311_vllm_pgo_s3b_v2_manifestfix -maxdepth 2 -name '*.py' 2>/dev/null | head -15

    echo
    echo "===== 6. profile_control.py（pgo_runtime import 的）====="
    find /home/g30061491 -maxdepth 3 -name 'profile_control.py' 2>/dev/null | head -3
    for f in $(find /home/g30061491 -maxdepth 3 -name 'profile_control.py' 2>/dev/null | head -1); do
        echo "--- $f ---"
        head -50 "$f" 2>/dev/null
    done

    echo
    echo "===== 7. 是否有 CPY311_PGO_CONFIG 配置文件 ====="
    find /home/g30061491 /home/z00992651 -maxdepth 4 -name '*pgo*config*' -o -maxdepth 4 -name '*config*.json' 2>/dev/null | head -8

    echo
    echo "===== 8. z 的 opt 目录（安装产物）====="
    ls -la /home/z00992651/opt/ 2>/dev/null | head -15
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
