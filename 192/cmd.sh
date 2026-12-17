#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。看 /home/w00937119/hugetext_20261112.zip → 解包 → 用 opt venv 编 _hugetext；复核 torch_fastpath 生效；找 mimalloc 源。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
V=/opt/corex311-cpython-vllm
HG=/home/qch/plugins/hugetext

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：hugetext 从 zip 解包 + 编 x86 _hugetext + 复核 torch_fastpath"

  echo
  echo "===== 1. 看 /home/w00937119/hugetext_20261112.zip ====="
  ls -la /home/w00937119/hugetext_20261112.zip 2>&1
  unzip -l /home/w00937119/hugetext_20261112.zip 2>/dev/null | head -30

  echo
  echo "===== 2. 解包到 $HG ====="
  rm -rf "$HG"; mkdir -p "$HG"
  unzip -q /home/w00937119/hugetext_20261112.zip -d "$HG" 2>&1 | tail -2
  find "$HG" -maxdepth 3 | head -30

  echo
  echo "===== 3. 用 opt venv python 编 _hugetext（setup.py build_ext --inplace）====="
  P=$(find "$HG" -maxdepth 3 -type d -name pkg | head -1)
  echo "pkg dir: $P"
  docker exec "$CT" bash -lc "
    set -e
    cd $P
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python -V
    env -u PYTHONPATH -u PYTHONHOME $V/bin/python setup.py build_ext --inplace 2>&1 | tail -12
    ls -l $P/src/_hugetext*.so 2>&1
  " 2>&1 | tail -20

  echo
  echo "===== 4. 按文档布局 runtime（.so + hugetext.py + sitecustomize.py）====="
  SRC=$(find "$HG" -maxdepth 4 -type f -name 'sitecustomize.py' | head -1)
  echo "sitecustomize src: $SRC"
  ls -l "$P/src" 2>/dev/null | head
  mkdir -p "$HG/runtime"
  cp -f "$P/src"/_hugetext*.so "$HG/runtime/" 2>/dev/null
  cp -f "$P/src/hugetext.py" "$HG/runtime/" 2>/dev/null
  if [ -n "$SRC" ]; then cp -f "$SRC" "$HG/runtime/"; else
    # generate sitecustomize per doc
    cat > "$HG/runtime/sitecustomize.py" <<'PY'
import os
if os.environ.get("HUGETEXT_LIBS"):
    import hugetext
    hugetext.install()
PY
  fi
  ls -l "$HG/runtime"

  echo
  echo "===== 5. 冒烟：HUGETEXT_LIBS + 单进程验证 ====="
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME PYTHONPATH=$HG/runtime \
        HUGETEXT_LIBS='libpython3.11,libtorch_cpu,libtorch_python,_multiarray_umath' \
        $V/bin/python -c '
import torch, numpy, hugetext
print(\"torch\", torch.__version__)
print(\"report:\")
import json; print(json.dumps(hugetext.report(), indent=1)[:1500])
' 2>&1 | tail -30
  " 2>&1 | tail -35

  echo
  echo "===== 6. 复核 torch_fastpath 在 import torch 之后启用 ====="
  docker exec "$CT" bash -lc "
    cd /tmp
    env -u PYTHONPATH -u PYTHONHOME TORCH_MODULE_ATTR_FASTPATH=slot_native $V/bin/python -c '
import torch
import torch_module_attr_fastpath as t
print(\"status\", t.status())
' 2>&1 | tail -5
  " 2>&1 | tail -6

  echo
  echo "===== 7. 找 mimalloc 源/产物（也许 /home/w00937119 也有）====="
  find /home/w00937119 /home/qch/plugins -maxdepth 3 -iname '*mimalloc*' 2>/dev/null | head -10
  echo "-- 出网/代理（下载 mimalloc 源用）--"
  (source /home/qch/env/set_proxy.sh 2>/dev/null; timeout 15 curl -sI --max-time 12 https://github.com/microsoft/mimalloc/archive/refs/tags/v3.6.1.tar.gz 2>&1 | head -3)
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
