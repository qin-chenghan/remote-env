#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 G1 产物与 32 libpython 是否同一份。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

I=/home/g30061491/cpy311_vllm_pgo/install/G1/20261020T032332Z_93f44857

{
    echo "### server: $SERVER"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：G1 安装产物 SHA256 对比 32"

    echo
    echo "===== 1. G1 安装产物清单 ====="
    ls -la "$I/lib/" 2>/dev/null | head -10
    echo
    echo "===== 2. libpython SHA256 ====="
    sha256sum "$I/lib/libpython3.11.so.1.0" 2>/dev/null
    echo "32 侧: 6a91d44596bd096c393464288914f1e2c112b567e6f1e3007a2596d45a2e0358  (21548040 bytes)"

    echo
    echo "===== 3. 文件大小对比 ====="
    stat -c '%s %n' "$I/lib/libpython3.11.so.1.0" 2>/dev/null

    echo
    echo "===== 4. G1 install 里的 python 可执行 ====="
    ls -l "$I/bin/" 2>/dev/null | head -8
    sha256sum "$I/bin/python3.11" 2>/dev/null
    echo "32 侧 python 大小见先前检查（72264 附近）"

    echo
    echo "===== 5. G1 install 里的 sysconfig 记录 ====="
    find "$I" -name "_sysconfigdata_*.py" 2>/dev/null | head -2
    grep -hE "'PROFILE_TASK'|'PY_CFLAGS_NODIST'" "$I"/lib/python3.11/_sysconfigdata_*.py 2>/dev/null | head -4

    echo
    echo "===== 6. G1 source 是否被改过（有 pgo 补丁痕迹吗）====="
    S=/home/g30061491/cpy311_vllm_pgo/build/G1/20261020T032332Z_93f44857/source/Python-3.11.6
    find "$S" -maxdepth 2 -name '*pgo*' -o -maxdepth 2 -name '*bridge*' -o -maxdepth 2 -name '*gcov*' 2>/dev/null | head -5
    echo "(空=无定制文件，纯标准编译)"
    echo "-- Modules/config.c 是否改过（之前发现它是新文件）--"
    ls -l "$S/Modules/config.c" 2>/dev/null

    echo
    echo "===== 7. latest_step 中 G1 的记录 ====="
    for f in /home/g30061491/cpy311_vllm_pgo/latest_step*.json; do
        if grep -q "G1" "$f" 2>/dev/null; then
            echo "--- $(basename $f) ---"; cat "$f"
        fi
    done
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
