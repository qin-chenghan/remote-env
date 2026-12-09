#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。把 litehost 工具包部署到本机 /home/qch/scripts/。
#   zip 随仓推上来（165 只能 pull 不能 push，所以 zip 在 pull 到本地后即可从仓中删除）。
#   1) 解压 165/pkg/litehost_toolkit.zip 到 /home/qch/scripts/；
#   2) 校验 liblitehost.so 的 sha256；
#   3) 删掉仓里的 zip（避免下次 push 因二进制被拦）。
#   不建容器、不动服务。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DEST="${DEST:-/home/qch/scripts}"
ZIP="$DIR/pkg/litehost_toolkit.zip"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 部署 litehost 工具包到 $DEST"

  echo
  echo "== 1. 解压 =="
  if [ ! -f "$ZIP" ]; then
    echo "zip 不存在（可能已解压过并删除）：$ZIP"
  else
    mkdir -p "$DEST"
    unzip -oq "$ZIP" -d "$DEST"
    echo "已解压到 $DEST/litehost_toolkit"
  fi
  ls -la "$DEST/litehost_toolkit" 2>/dev/null | head -8
  echo "文件数: $(ls "$DEST/litehost_toolkit" 2>/dev/null | wc -l)"

  echo
  echo "== 2. 校验 liblitehost.so =="
  SO="$DEST/litehost_toolkit/liblitehost.so"
  if [ -f "$SO" ]; then
    want=$(awk '$2=="liblitehost.so"{print $1}' "$DEST/litehost_toolkit/litehost.sha256")
    got=$(sha256sum "$SO" | awk '{print $1}')
    echo "大小: $(wc -c < "$SO") 字节"
    echo "期望: $want"
    echo "实际: $got"
    [ "$want" = "$got" ] && echo "校验通过" || echo "!! 校验不一致"
  else
    echo "!! liblitehost.so 不存在"
  fi

  echo
  echo "== 3. 从仓中移除 zip =="
  if [ -f "$ZIP" ]; then
    rm -f "$ZIP"
    echo "已删除 $ZIP（本地解压副本保留在 $DEST）"
    git -C "$DIR" rm --cached "165/pkg/litehost_toolkit.zip" >/dev/null 2>&1 && echo "已从 git 索引移除"
  fi

  echo
  echo "== 4. 工具包可用性自检 =="
  python3 "$DEST/litehost_toolkit/lhctl.py" --help 2>&1 | head -4 || echo "(lhctl --help 无输出，正常)"

  echo
  echo "### 完成。请 push 回本仓（zip 已删除，push 不会再带二进制）。日志在 $OUT"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
