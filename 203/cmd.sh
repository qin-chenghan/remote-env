#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。203 建最终 PGO venv /home/qch/opt/corex311-cpython-vllm（V1 python + corex311 site-packages）
#       → 验证 → r14 安装 → torch_fastpath 编译安装 → mimalloc 编译 → hugetext 编译部署。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
V=/home/qch/opt/corex311-cpython-vllm
SP=$V/lib/python3.11/site-packages
V1INC=/home/qch/opt/cpython-vllm/V1/include/python3.11
PLUG=/home/qch/plugins
R14=$PLUG/r14/host-opt-pr-validation-20261106-r14
HG=$PLUG/hugetext/hugetext_20261112
MK=$PLUG/mimalloc

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：203 PGO venv + r14 + torch_fastpath + mimalloc + hugetext"
  echo

  echo "===== 1. 建 PGO venv ====="
  $DOLD exec $CT bash -lc "
    set -e
    unset PYTHONPATH PYTHONHOME
    if [ ! -d $V ]; then
      /home/qch/opt/cpython-vllm/V1/bin/python3.11 -m venv $V
      cp -a /opt/corex311/lib/python3.11/site-packages/. $SP/
      echo venv-created
    else
      echo venv-exists
    fi
    $V/bin/python -c 'import sys; print(sys.prefix, sys.version.split()[0]); print(sys.executable)'
    $V/bin/python -c 'import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)' 2>&1 | tail -1
    $V/bin/python -c 'import sysconfig; print(\"CFLAGS_NODIST has profile-use:\", \"-fprofile-use\" in (sysconfig.get_config_var(\"PY_CFLAGS_NODIST\") or \"\"))'
  " 2>&1 | tail -8

  echo
  echo "===== 2. r14 安装 ====="
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source $V/bin/activate
    cd $R14
    python3 scripts/install.py --root $SP --dry-run 2>&1 | tail -3
    python3 scripts/install.py --root $SP 2>&1 | tail -8
    python3 scripts/install.py --root $SP --check 2>&1 | tail -2
    python3 scripts/verify.py --root $SP 2>&1 | tail -5
  " 2>&1 | tail -20

  echo
  echo "===== 3. torch_module_attr_fastpath 装进 PGO venv 并编译 _native.c ====="
  $DOLD exec $CT bash -lc "
    set -e
    unset PYTHONPATH PYTHONHOME
    mkdir -p $SP/torch_module_attr_fastpath
    cp -f $PLUG/torch_attr_fastpath/torch_module_attr_fastpath/__init__.py $SP/torch_module_attr_fastpath/
    cp -f $PLUG/torch_attr_fastpath/torch_module_attr_fastpath/_native.c $SP/torch_module_attr_fastpath/
    cp -f $PLUG/torch_attr_fastpath/torch_module_attr_fastpath_bootstrap.py $SP/
    cp -f $PLUG/torch_attr_fastpath/torch_module_attr_fastpath.pth $SP/
    cp -a $PLUG/torch_attr_fastpath/torch_module_attr_fastpath-0.1.0.dev2.dist-info $SP/
    EXT=\$($V/bin/python -c 'import sysconfig; print(sysconfig.get_config_var(\"EXT_SUFFIX\"))')
    rm -f $SP/torch_module_attr_fastpath/_native*.so
    gcc -O2 -shared -fPIC -I$V1INC $SP/torch_module_attr_fastpath/_native.c -o $SP/torch_module_attr_fastpath/_native\$EXT 2>&1 | tail -5
    ls -l $SP/torch_module_attr_fastpath/
  " 2>&1 | tail -10
  echo "-- 冒烟（默认 / slot_native）--"
  $DOLD exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    $V/bin/python -c 'import torch, torch_module_attr_fastpath as m; print(\"default\", m.status())' 2>&1 | tail -1
    TORCH_MODULE_ATTR_FASTPATH=slot_native $V/bin/python -c 'import torch, torch_module_attr_fastpath as m; print(\"slot_native\", m.status())' 2>&1 | tail -1
  " 2>&1 | tail -4

  echo
  echo "===== 4. mimalloc 编译 ====="
  $DOLD exec $CT bash -lc "
    set -e
    cd $MK/mimalloc-3.6.1
    rm -rf build && mkdir build && cd build
    cmake .. -DCMAKE_BUILD_TYPE=Release -DMI_BUILD_SHARED=ON -DMI_BUILD_STATIC=ON \
      -DMI_BUILD_OBJECT=OFF -DMI_BUILD_TESTS=OFF -DMI_OPT_ARCH=OFF -DMI_PROFILE=OFF -DMI_STATS=OFF \
      -DCMAKE_INSTALL_PREFIX=$MK/install > $MK/cmake.log 2>&1
    make -j8 > $MK/build.log 2>&1
    make install > $MK/install.log 2>&1
    ls -la $MK/install/lib/libmimalloc.so*
  " 2>&1 | tail -5

  echo
  echo "===== 5. hugetext 编译 + runtime ====="
  $DOLD exec $CT bash -lc "
    set -e
    cd $HG/pkg
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python setup.py build_ext --inplace > $HG/build.log 2>&1 || { tail -20 $HG/build.log; exit 1; }
    ls -la $HG/pkg/src/_hugetext*.so
    rm -rf $HG/runtime && mkdir -p $HG/runtime
    cp -f $HG/pkg/src/_hugetext*.so $HG/pkg/src/hugetext.py $HG/root/sitecustomize.py $HG/runtime/
    ls -la $HG/runtime/
  " 2>&1 | tail -8

  echo
  echo "### 完成：203 opt 组件部署"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
