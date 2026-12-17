#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。修 torch_module_attr_fastpath 编译（用 V1 include 路径）+ 冒烟；同时看 hugetext 源码是否要从 32 拷。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
V=/opt/corex311-cpython-vllm
SP=$V/lib/python3.11/site-packages
INC=/opt/cpython-vllm/V1/include/python3.11

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修 torch_fastpath 编译 + hugetext 准备"

  echo
  echo "===== 1. 找 Python.h / pycore_dict.h ====="
  docker exec "$CT" bash -lc "
    ls -l $INC/Python.h $INC/internal/pycore_dict.h 2>&1
    ls -d /opt/cpython-vllm/V1/include/python3.11 /opt/python-3.11.6/include/python3.11 2>&1
  " 2>&1 | head -8

  echo
  echo "===== 2. 编译 _native.c（用 V1 include）====="
  docker exec "$CT" bash -lc "
    set -e
    EXT=\$(/opt/corex311/bin/python3 -c 'import sysconfig; print(sysconfig.get_config_var(\"EXT_SUFFIX\"))')
    gcc -O2 -shared -fPIC -I$INC \
        $SP/torch_module_attr_fastpath/_native.c \
        -o $SP/torch_module_attr_fastpath/_native\$EXT 2>&1 | tail -10
    ls -l $SP/torch_module_attr_fastpath/
  " 2>&1 | tail -10

  echo
  echo "===== 3. 冒烟：slot_native 加载 ====="
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME TORCH_MODULE_ATTR_FASTPATH=slot_native $V/bin/python -c '
import torch_module_attr_fastpath as t
print(\"version\", t.__version__)
print(\"status\", t.status())
' 2>&1 | tail -8
  " 2>&1 | tail -10

  echo
  echo "===== 4. 默认 off 检查 ====="
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c 'import torch; print(\"torch\", torch.__version__)' 2>&1 | tail -2
  " 2>&1 | tail -5

  echo
  echo "===== 5. hugetext 源码是否在 192 ====="
  ls -d /home/qch/plugins/hugetext /home/z30059427/hugetext* 2>/dev/null || echo "hugetext 源码不在 192（需从 32 拷 /home/z30059427/hugetext_20261112/）"
  echo "-- THP 状态 --"
  cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null
  cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size 2>/dev/null
  docker exec "$CT" bash -lc 'cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null; cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size 2>/dev/null'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
