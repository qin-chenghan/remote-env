#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。等 Mac 传来的 NGC 层 tar（/home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar）：
#   有 → 解 tar + 拼 rootfs；没有 → 停旧 fetch 任务、提示等待。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TAR=/home/qch/transfer/xhs-18132-ngc-tf-arm64-layers.tar

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：解 NGC 层 tar → 拼 rootfs"
  echo

  echo "===== 0. 现状 ====="
  ls -la /home/qch/transfer/ 2>/dev/null | tail -6
  pgrep -af 'fetch_ngc_tf' | grep -v pgrep | head -3 || echo "(无 fetch 进程)"
  df -h / | tail -1
  echo

  if [[ -s "$TAR" ]]; then
    echo "===== 1. tar 已到 → 解包拼 rootfs ====="
    bash "$DIR/scripts/setup_ngc_rootfs_from_tar.sh" 2>&1
    echo "setup_rc=$?"
  else
    echo "===== 1. tar 未到；停旧 fetch 任务，等传输 ====="
    for p in $(pgrep -f 'fetch_ngc_tf' 2>/dev/null); do echo "kill $p"; kill "$p" 2>/dev/null || true; done
    sleep 1
    for p in $(pgrep -f 'fetch_ngc_tf' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
    echo "已停 fetch；tar 到位后重跑本脚本"
  fi
  echo
  echo "### 完成：NGC rootfs 准备"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
