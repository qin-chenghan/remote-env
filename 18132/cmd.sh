#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。用户传完 NGC 层 tar 后执行：
#   解 tar → 校验层 size → 拼 rootfs（/home/qch/ngc_tf/25.02-tf2-py3/rootfs）。
#   幂等：rootfs 已就绪（ROOTFS_READY）则只打印现状；tar 不在则提示等待。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TAR=/home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar
if [[ ! -s "$TAR" ]]; then
  ALT=$(ls -S /home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar* 2>/dev/null | head -1)
  [[ -n "$ALT" ]] && TAR="$ALT"
fi
DEST=/home/qch/ngc_tf/25.02-tf2-py3

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：解 NGC 层 tar → 拼 rootfs"
  echo

  echo "===== 0. 现状 ====="
  ls -la "$TAR" 2>/dev/null || echo "TAR 未到: $TAR"
  ls -la /home/qch/transfer/ 2>/dev/null | tail -4
  df -h / | tail -1
  [[ -f "$DEST/ROOTFS_READY" ]] && echo "ROOTFS_READY 已存在 $(cat $DEST/ROOTFS_READY)"
  echo

  if [[ -f "$DEST/ROOTFS_READY" ]]; then
    echo "===== rootfs 已就绪（跳过）====="
    du -sh "$DEST/rootfs" 2>/dev/null
    ls "$DEST/rootfs" | head -10
  elif [[ -s "$TAR" ]]; then
    echo "===== 1. tar 已到 → 解包拼 rootfs ====="
    bash "$DIR/scripts/setup_ngc_rootfs_from_tar.sh" 2>&1
    echo "setup_rc=$?"
  else
    echo "===== tar 未到；等传输完成后再执行 ====="
  fi
  echo
  echo "### 完成：NGC rootfs"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
