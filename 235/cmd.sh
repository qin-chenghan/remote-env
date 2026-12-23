#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。opt 组件编译/安装（在 PGO venv / 独立目录，不动 base venv）：
#       mimalloc 编译、hugetext 编译+部署 runtime、torch_fastpath 装进 PGO venv、各冒烟；
#       并把 opt 脚本 PREFIX 改为 PGO venv + dry-run。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0
V=/home/qch/opt/corex311-cpython-vllm
SP=$V/lib/python3.11/site-packages
PLUG=/home/qch/plugins
MK=$PLUG/mimalloc
HG=$PLUG/hugetext/hugetext_20261112
SRC="$DIR/payload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：opt 组件编译/安装 + 冒烟"
  echo

  echo "===== 1. mimalloc 编译 ====="
  docker exec $CT bash -lc "
    set -e
    cd $MK/mimalloc-3.6.1
    rm -rf build && mkdir build && cd build
    cmake .. -DCMAKE_BUILD_TYPE=Release -DMI_BUILD_SHARED=ON -DMI_BUILD_STATIC=ON \
      -DMI_BUILD_OBJECT=OFF -DMI_BUILD_TESTS=OFF -DMI_OPT_ARCH=OFF -DMI_PROFILE=OFF -DMI_STATS=OFF \
      -DCMAKE_INSTALL_PREFIX=$MK/install > $MK/cmake.log 2>&1
    make -j8 > $MK/build.log 2>&1
    make install > $MK/install.log 2>&1
    ls -la $MK/install/lib/libmimalloc.so*
  " 2>&1 | tail -8
  echo "-- mimalloc 冒烟 --"
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    LD_PRELOAD=$MK/install/lib/libmimalloc.so.3.6 $V/bin/python -c '
import torch, numpy
maps=open(\"/proc/self/maps\").read()
print(\"mimalloc_in_maps:\", \"libmimalloc\" in maps, \"torch\", torch.__version__, \"numpy\", numpy.__version__)
' 2>&1 | tail -2
  "

  echo
  echo "===== 2. hugetext 编译 + runtime 部署 ====="
  docker exec $CT bash -lc "
    set -e
    cd $HG/pkg
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python setup.py build_ext --inplace > $HG/build.log 2>&1 || { tail -20 $HG/build.log; exit 1; }
    ls -la $HG/pkg/src/_hugetext*.so
    rm -rf $HG/runtime && mkdir -p $HG/runtime
    cp -f $HG/pkg/src/_hugetext*.so $HG/pkg/src/hugetext.py $HG/root/sitecustomize.py $HG/runtime/
    ls -la $HG/runtime/
  " 2>&1 | tail -10
  echo "-- hugetext 冒烟 --"
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    mkdir -p /tmp/hg_smoke && rm -f /tmp/hg_smoke/*.json
    PYTHONPATH=$HG/runtime HUGETEXT_LIBS='libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath' HUGETEXT_REPORT=/tmp/hg_smoke \
      $V/bin/python -c 'import torch, numpy; print(\"torch\", torch.__version__, \"numpy\", numpy.__version__)' 2>&1 | tail -2
    ls -la /tmp/hg_smoke/ 2>/dev/null | head -5
    for f in /tmp/hg_smoke/*.json; do [ -f \"\$f\" ] && head -c 400 \"\$f\" && echo; done 2>/dev/null | head -6
  "

  echo
  echo "===== 3. torch_module_attr_fastpath 装进 PGO venv ====="
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    $V/bin/python -m pip install --no-deps --force-reinstall $PLUG/torch_module_attr_fastpath-0.1.0.dev2-cp311-cp311-linux_aarch64.whl 2>&1 | tail -2
    ls $SP | grep -i torch_module_attr
  " 2>&1 | tail -6
  echo "-- torch_fastpath 冒烟（默认 off / slot_native） --"
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    $V/bin/python -c 'import torch, torch_module_attr_fastpath as m; print(\"default\", m.status())' 2>&1 | tail -1
    TORCH_MODULE_ATTR_FASTPATH=slot_native $V/bin/python -c 'import torch, torch_module_attr_fastpath as m; print(\"slot_native\", m.status())' 2>&1 | tail -1
  "

  echo
  echo "===== 4. 融合算子三特性开关确认 ====="
  grep -n 'VLLM_PREFILL_FUSE\|VLLM_FUSE_QK_ROPE\|VLLM_FUSE_QK_KVSTORE\|VLLM_FUSE_LINEAR_AR\|VLLM_FUSE_GREEDY_MAX\|PLUGIN_PATH' /home/qch/scripts/litehost_perf/vllmBench_lite_opt.sh | head -12
  echo "-- 插件文件 --"
  ls /home/qch/plugins/prefill_fuse/vllm_prefill_fuse/__init__.py /home/qch/plugins/qkkv/vllm_qkkv_fuse/__init__.py 2>/dev/null
  echo "-- 冒烟：插件在 PGO venv 下可导入（PYTHONPATH） --"
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    PYTHONPATH=/home/qch/plugins/prefill_fuse:/home/qch/plugins/qkkv $V/bin/python -c '
import importlib.util as u
for m in ("vllm_prefill_fuse","vllm_qkkv_fuse","vllm_greedy_fuse"):
    print(m, bool(u.find_spec(m)))
' 2>&1 | tail -4
  "

  echo
  echo "===== 5. 更新 opt 脚本 PREFIX 为 PGO venv + dry-run ====="
  sed -i 's|^PREFIX="${PREFIX:-/home/qch/opt/corex311-opt}"|PREFIX="${PREFIX:-/home/qch/opt/corex311-cpython-vllm}"|' /home/qch/scripts/litehost_perf/vllmBench_lite_opt.sh
  grep -n '^PREFIX=' /home/qch/scripts/litehost_perf/vllmBench_lite_opt.sh | head -2
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    cd /home/qch/scripts/litehost_perf
    export HOST_DRY_RUN=1
    bash ./vllmBench_lite_opt.sh
  " 2>&1 | tail -12

  echo
  echo "### 完成：opt 组件编译/安装/冒烟"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
