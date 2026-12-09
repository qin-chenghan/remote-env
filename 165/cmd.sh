#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。在 165 上编译昇腾版 liblitehost.so。
#   源码随仓推上来（tgz 到机器后即删除，避免二进制/压缩包影响 push）。
#   1) 解压源码到 /home/qch/scripts/litehost_ascend/；
#   2) 容器内跑 build_ascend.py，产出 liblitehost.so；
#   3) 校验导出符号里有 aclrtSynchronizeStream/Event/Device；
#   4) 删掉仓里的 tgz。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT="${CT:-165-vllm023}"
CANNR="${CANNR:-/usr/local/Ascend/cann-9.1.0}"
DEST="${DEST:-/home/qch/scripts/litehost_ascend}"
TGZ="$DIR/pkg/litehost_ascend_src.tgz"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 在 165 上构建昇腾版 liblitehost.so"

  echo
  echo "== 1. 解压源码 =="
  if [ -f "$TGZ" ]; then
    mkdir -p "$DEST"; tar xzf "$TGZ" -C "$DEST"
    echo "解压到 $DEST"; ls -la "$DEST"
  else
    echo "tgz 不在（可能已解压过）；检查已有源码："
    ls -la "$DEST" 2>/dev/null || { echo "!! 没有源码，无法继续"; exit 1; }
  fi

  echo
  echo "== 2. 容器内编译 =="
  docker exec "$CT" bash -lc "
    set -o pipefail
    D=$DEST
    ls \$D/litehost.c \$D/build_ascend.py >/dev/null || { echo MISSING_SRC; exit 2; }
    cd \$D && python3 build_ascend.py --cann-root $CANNR --out \$D/liblitehost.so
  " 2>&1 | tail -20

  echo
  echo "== 3. 校验产物 =="
  if [ -f "$DEST/liblitehost.so" ]; then
    ls -la "$DEST/liblitehost.so"
    echo "-- 导出符号（应含 aclrt* 与 litehost_*）--"
    nm -D --defined-only "$DEST/liblitehost.so" 2>/dev/null | grep -E "aclrtSynchronize|litehost_" | head -12
    echo "-- 哈希 --"; sha256sum "$DEST/liblitehost.so"
  else
    echo "!! 未生成 liblitehost.so"
  fi

  echo
  echo "== 4. 删除仓里的 tgz =="
  if [ -f "$TGZ" ]; then
    rm -f "$TGZ"; git -C "$DIR" rm --cached "165/pkg/litehost_ascend_src.tgz" >/dev/null 2>&1
    echo "已删除 $TGZ 并从索引移除"
  fi

  echo
  echo "### 完成。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
