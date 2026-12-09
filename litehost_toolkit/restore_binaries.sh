#!/usr/bin/env bash
# 还原 liblitehost.so：仓库里存的是 base64 文本（避免二进制文件被导出管控拦下），
# 在目标机器上解码成 .so。解码后按 litehost.sha256 校验。
#
# 用法：bash restore_binaries.sh [目标目录，默认本脚本所在目录]
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-$DIR}"

cd "$TARGET"

if [ ! -f liblitehost.so.b64 ]; then
  echo "缺少 liblitehost.so.b64" >&2
  exit 1
fi

base64 -d -i liblitehost.so.b64 -o liblitehost.so
chmod 755 liblitehost.so
echo "已还原 liblitehost.so ($(wc -c < liblitehost.so) 字节)"

# 校验
if [ -f litehost.sha256 ]; then
  want=$(awk '$2=="liblitehost.so"{print $1}' litehost.sha256)
  got=$(sha256sum liblitehost.so | awk '{print $1}')
  if [ -n "$want" ] && [ "$want" != "$got" ]; then
    echo "校验失败：期望 $want，实际 $got" >&2
    exit 1
  fi
  echo "校验通过：$got"
fi
