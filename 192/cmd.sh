#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。下载 mimalloc v3.6.1 源码（代理）→ 容器内 cmake 编 x86 → 装到 /home/qch/plugins/mimalloc → 冒烟。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
M=/home/qch/plugins/mimalloc

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：下载并构建 mimalloc v3.6.1（x86）"

  echo
  echo "===== 1. 下载源码（代理）====="
  mkdir -p "$M"
  if [ ! -f "$M/v3.6.1.tar.gz" ]; then
    (source /home/qch/env/set_proxy.sh 2>/dev/null
     curl -fL --retry 3 --max-time 120 \
       https://github.com/microsoft/mimalloc/archive/refs/tags/v3.6.1.tar.gz \
       -o "$M/v3.6.1.tar.gz" 2>&1 | tail -3)
  fi
  ls -lh "$M/v3.6.1.tar.gz"
  tar tzf "$M/v3.6.1.tar.gz" 2>/dev/null | head -3

  echo
  echo "===== 2. 解包 ====="
  cd "$M" && rm -rf mimalloc-3.6.1 && tar xzf v3.6.1.tar.gz && ls mimalloc-3.6.1 | head -5

  echo
  echo "===== 3. 容器内 cmake 构建（按文档参数）====="
  docker exec "$CT" bash -lc "
    set -e
    cd $M/mimalloc-3.6.1
    mkdir -p build && cd build
    cmake .. \
      -DCMAKE_BUILD_TYPE=Release \
      -DMI_BUILD_SHARED=ON \
      -DMI_BUILD_STATIC=ON \
      -DMI_BUILD_OBJECT=OFF \
      -DMI_BUILD_TESTS=OFF \
      -DMI_OPT_ARCH=OFF \
      -DMI_PROFILE=OFF \
      -DMI_STATS=OFF \
      -DCMAKE_INSTALL_PREFIX=$M/install 2>&1 | tail -5
    make -j8 2>&1 | tail -5
    make install 2>&1 | tail -5
  " 2>&1 | tail -20

  echo
  echo "===== 4. 产物 ====="
  find "$M/install" -maxdepth 4 \( -name 'libmimalloc*' \) 2>/dev/null | head -10
  ls -l "$M/install/lib/libmimalloc.so.3.6" 2>/dev/null || ls -l "$M/mimalloc-3.6.1/build/libmimalloc.so.3.6" 2>/dev/null

  echo
  echo "===== 5. 冒烟：LD_PRELOAD mimalloc 到 opt venv 的 python ====="
  MM=$(ls "$M/install/lib/libmimalloc.so.3.6" 2>/dev/null || ls "$M/mimalloc-3.6.1/build/libmimalloc.so.3.6" 2>/dev/null | head -1)
  echo "libmimalloc=$MM"
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME \
      LD_PRELOAD=$MM MIMALLOC_PURGE_DELAY=5000 MIMALLOC_ARENA_IS_NUMA_LOCAL=1 \
      /opt/corex311-cpython-vllm/bin/python -c '
import torch, numpy
print(\"torch\", torch.__version__, \"numpy\", numpy.__version__)
print(\"mimalloc loaded:\", any(\"mimalloc\" in l for l in open(\"/proc/self/maps\").read().splitlines()))
' 2>&1 | tail -5
  " 2>&1 | tail -8
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
