#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。验证 opt 组件（不动 base venv）：r14 dry-run、torch_fastpath 装到独立 site 并冒烟、
#       mimalloc 下载编译（走代理）、hugetext 来源确认（缺源码则列清需要什么）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
PLUG=$H/plugins
VENV=/home/z00992651/opt/corex311
SP=$VENV/lib/python3.11/site-packages

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：opt 组件验证（不动 base venv）"
  echo

  echo "===== 1. base 9 case 进度（只读） ====="
  tail -3 $H/scripts/litehost_perf/base_run.log 2>/dev/null
  pgrep -af "vllmBench_lite_base|api_server" | head -3 || echo "无进程"

  echo
  echo "===== 2. r14 dry-run（只读检查 baseline + 补丁可应用） ====="
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/plugins/r14/host-opt-pr-validation-20261106-r14
    sha256sum -c SHA256SUMS 2>&1 | tail -3
    python3 scripts/install.py --root $SP --dry-run 2>&1 | tail -5
  " 2>&1 | tail -12

  echo
  echo "===== 3. torch_module_attr_fastpath 安装到独立 site + 冒烟（不改 base venv） ====="
  TF=$PLUG/tf_site
  rm -rf "$TF" && mkdir -p "$TF"
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    python3 -m pip install --no-deps --target $TF /home/qch/plugins/torch_module_attr_fastpath-0.1.0.dev2-cp311-cp311-linux_aarch64.whl 2>&1 | tail -3
  " 2>&1 | tail -5
  ls "$TF" 2>/dev/null | head
  echo "-- 冒烟（默认 off / slot_native）--"
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    PYTHONPATH=$TF python3 -c '
import torch
import torch_module_attr_fastpath as m
print(\"default\", m.status() if hasattr(m,\"status\") else \"n/a\")
' 2>&1 | tail -3
    TORCH_MODULE_ATTR_FASTPATH=slot_native PYTHONPATH=$TF python3 -c '
import torch, torch_module_attr_fastpath as m
print(\"slot_native\", m.status() if hasattr(m,\"status\") else \"n/a\")
' 2>&1 | tail -3
  " 2>&1 | tail -10

  echo
  echo "===== 4. mimalloc v3.6.1 下载 + 编译（走代理，容器内） ====="
  MK=$PLUG/mimalloc
  if [[ ! -f "$MK/install/lib/libmimalloc.so.3.6" ]]; then
    mkdir -p "$MK"
    docker exec corex5-v0.23.0 bash -lc "
      source /home/qch/env/set_proxy.sh
      cd $MK
      if [[ ! -f v3.6.1.tar.gz ]]; then
        curl -fL --retry 3 -o v3.6.1.tar.gz https://github.com/microsoft/mimalloc/archive/refs/tags/v3.6.1.tar.gz 2>&1 | tail -2
      fi
      tar xzf v3.6.1.tar.gz 2>&1 | tail -1
      cd mimalloc-3.6.1
      rm -rf build && mkdir build && cd build
      cmake .. -DCMAKE_BUILD_TYPE=Release -DMI_BUILD_SHARED=ON -DMI_BUILD_STATIC=ON -DMI_BUILD_OBJECT=OFF -DMI_BUILD_TESTS=OFF -DMI_OPT_ARCH=OFF -DMI_PROFILE=OFF -DMI_STATS=OFF -DCMAKE_INSTALL_PREFIX=$MK/install > $MK/cmake.log 2>&1 || { tail -20 $MK/cmake.log; exit 1; }
      make -j8 > $MK/build.log 2>&1 || { tail -20 $MK/build.log; exit 1; }
      make install > $MK/install.log 2>&1 || { tail -20 $MK/install.log; exit 1; }
      ls -la $MK/install/lib/
    " 2>&1 | tail -12
  else
    echo "mimalloc 已存在: $MK/install/lib/libmimalloc.so.3.6"
  fi
  echo "-- mimalloc 冒烟（LD_PRELOAD）--"
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    LD_PRELOAD=$MK/install/lib/libmimalloc.so.3.6 python3 -c '
import torch, numpy
maps=open(\"/proc/self/maps\").read()
print(\"mimalloc_in_maps:\", \"libmimalloc\" in maps, \"torch\", torch.__version__, \"numpy\", numpy.__version__)
' 2>&1 | tail -3
  " 2>&1 | tail -5

  echo
  echo "===== 5. hugetext 来源确认 ====="
  find /home /data /opt /usr/local -maxdepth 5 \( -iname "*hugetext*" \) 2>/dev/null | grep -vE "vllmBench" | head -10
  echo "-- 需要: hugetext_20261112.zip（pkg/setup.py, pkg/src/_hugetext.c, pkg/src/hugetext.py, root/sitecustomize.py）--"
  echo "-- 若 235 没有，需从 32 归档 /home/z30059427/hugetext_20261112/ 或其他机拷 --"

  echo
  echo "===== 6. plugins 导入冒烟（prefill_fuse / qkkv，PYTHONPATH 方式，不改 venv） ====="
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    PYTHONPATH=/home/qch/plugins/prefill_fuse:/home/qch/plugins/qkkv python3 -c '
import importlib.util as u
for m in (\"vllm_prefill_fuse\",\"vllm_qkkv_fuse\",\"vllm_greedy_fuse\"):
    print(m, bool(u.find_spec(m)))
' 2>&1 | tail -5
  " 2>&1 | tail -8

  echo
  echo "### 完成：opt 组件验证"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
