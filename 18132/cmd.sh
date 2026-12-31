#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。din_mmoe GPU 最大 bs 探测（NGC rootfs chroot 内）：
#   逐档上探 8k→600k + 二分 + 稳定点 30 次。预估 ~595k（32 卡 580k）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：din_mmoe GPU 最大 bs 探测"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  echo

  echo "===== 1. MMoE GPU maxbs（chroot NGC rootfs）====="
  timeout 3600 bash "$DIR/scripts/mmoe_gpu_maxbs.sh" 2>&1
  echo "mmoe_maxbs_rc=$?"
  echo

  echo "### 完成：MMoE GPU maxbs"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
