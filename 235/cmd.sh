#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。把用户上传的 hugetext zip 以 base64 打印（用于同步到 remote-env 给 203 用）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：hugetext zip base64"
  Z=/home/qch/plugins/hugetext/hugetext_20261112.zip
  ls -la "$Z"
  sha256sum "$Z"
  echo "===BEGIN_B64==="
  base64 -w0 "$Z"
  echo
  echo "===END_B64==="
  echo "### 完成"
} 2>&1 | tee "$OUT"
