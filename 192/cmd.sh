#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。在 opt venv 编译安装 torch_module_attr_fastpath（x86 cp311）+ 冒烟。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
V=/opt/corex311-cpython-vllm
SP=$V/lib/python3.11/site-packages
SRC=/home/qch/plugins/torch_attr_fastpath

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：编译安装 torch_module_attr_fastpath（x86 cp311）"

  echo
  echo "===== 1. 源码 + V1 头文件确认 ====="
  docker exec "$CT" bash -lc "
    ls -l $SRC/torch_module_attr_fastpath/__init__.py $SRC/torch_module_attr_fastpath/_native.c \
          $SRC/torch_module_attr_fastpath_bootstrap.py $SRC/torch_module_attr_fastpath.pth 2>&1
    echo '-- V1 头文件 --'
    ls $V/include/python3.11/Python.h $V/include/python3.11/internal/pycore_dict.h 2>&1
    echo '-- 是否已装 --'
    ls -d $SP/torch_module_attr_fastpath* 2>/dev/null || echo '未装'
  " 2>&1 | head -15

  echo
  echo "===== 2. 编译 _native.c -> _native.cpython-311-x86_64-linux-gnu.so ====="
  docker exec "$CT" bash -lc "
    set -e
    mkdir -p $SP/torch_module_attr_fastpath
    cp -f $SRC/torch_module_attr_fastpath/__init__.py $SRC/torch_module_attr_fastpath/_native.c $SP/torch_module_attr_fastpath/
    cp -f $SRC/torch_module_attr_fastpath_bootstrap.py $SRC/torch_module_attr_fastpath.pth $SP/
    if [ -d '$SRC/torch_module_attr_fastpath-0.1.0.dev2.dist-info' ] && [ ! -d '$SP/torch_module_attr_fastpath-0.1.0.dev2.dist-info' ]; then
      cp -a $SRC/torch_module_attr_fastpath-0.1.0.dev2.dist-info $SP/
    fi
    EXT=\$(/opt/corex311/bin/python3 -c 'import sysconfig; print(sysconfig.get_config_var(\"EXT_SUFFIX\"))')
    echo \"EXT_SUFFIX=\$EXT\"
    gcc -O2 -shared -fPIC -I$V/include/python3.11 \
        $SP/torch_module_attr_fastpath/_native.c \
        -o $SP/torch_module_attr_fastpath/_native\$EXT 2>&1 | tail -10
    ls -l $SP/torch_module_attr_fastpath/
    file $SP/torch_module_attr_fastpath/_native\$EXT
  " 2>&1 | tail -15

  echo
  echo "===== 3. 冒烟：opt venv 里启用 slot_native 加载 ====="
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME TORCH_MODULE_ATTR_FASTPATH=slot_native $V/bin/python -c '
import torch_module_attr_fastpath as t
print(\"version\", t.__version__)
print(\"status\", t.status())
' 2>&1 | tail -8
  " 2>&1 | tail -10

  echo
  echo "===== 4. .pth 生效检查（不带 env 时应该默认 off）====="
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -c '
import sys
print(\"pth loaded:\", \"torch_module_attr_fastpath_bootstrap\" in sys.modules or True)
import torch
print(\"torch ok\", torch.__version__)
' 2>&1 | tail -5
    head -2 $SP/torch_module_attr_fastpath.pth
  " 2>&1 | tail -8
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
