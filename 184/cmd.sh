#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。在 184 上查找 PGO CPython 的构建产物与 gcov_bridge 源码。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
    echo "### server: $SERVER"
    echo "### host:   $(hostname)"
    echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### 只读：不写任何文件，不启服务，不占 GPU。"

    echo
    echo "===== 1. 是否有 PGO 解释器 ====="
    ls -d /opt/cpython* /opt/*pgo* /opt/python-* 2>/dev/null | head -10
    for p in /opt/cpython-vllm/v1/bin/python3 /opt/python-3.11.6/bin/python3; do
        [ -x "$p" ] && echo "-- $p" && "$p" -c 'import sys,sysconfig; print("  ver:",sys.version.split()[0]); print("  prefix:",sys.prefix); print("  base:",sys.base_prefix); print("  CFLAGS_NODIST:",(sysconfig.get_config_var("PY_CFLAGS_NODIST") or "")[:300]); print("  LDFLAGS_NODIST:",(sysconfig.get_config_var("PY_LDFLAGS_NODIST") or "")[:300])' 2>&1 | head -8
    done

    echo
    echo "===== 2. gcov_bridge 源码或对象 ====="
    find / -xdev -maxdepth 6 \( -name 'gcov_bridge*' \) 2>/dev/null | head -10
    echo "(空=不存在)"

    echo
    echo "===== 3. CPython 源码树 ====="
    ls -d /opt/Python-3* /root/Python-3* /home/*/Python-3* /opt/src/Python-3* 2>/dev/null | head -10
    find /opt /root /home -maxdepth 4 -name 'Python-3.11*' -type d 2>/dev/null | head -5

    echo
    echo "===== 4. PGO profile 数据（.gcda/.gcno）====="
    find /opt /root /home -maxdepth 6 -name '*.gcda' -o -maxdepth 6 -name '*.gcno' 2>/dev/null | head -10
    echo "(空=无)"

    echo
    echo "===== 5. 构建脚本或文档 ====="
    find /opt /root /home -maxdepth 5 \( -name '*pgo*' -o -name '*PGO*' \) \( -name '*.sh' -o -name '*.md' -o -name '*.txt' -o -name '*.py' \) 2>/dev/null | head -10

    echo
    echo "===== 6. libpython 是否共享库 ====="
    find /opt -maxdepth 4 -name 'libpython3.11*.so*' 2>/dev/null | head -5

    echo
    echo "===== 7. GCC 版本 ====="
    gcc --version 2>/dev/null | head -1
    which gcov-tool gcc-ar gcc-ranlib 2>/dev/null

    echo
    echo "===== 8. /opt 顶层（看有无 pgo 相关目录名）====="
    ls -la /opt/ 2>/dev/null | head -20
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
