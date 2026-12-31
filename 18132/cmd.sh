#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。NGC rootfs 已就绪 → chroot 跑 din_mmoe GPU 冒烟：
#   1) rootfs 里 python/tf 版本 + GPU 可见性
#   2) din_mmoe SavedModel 加载 + 前向（GPU）
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

ROOTFS=/home/qch/ngc_tf/25.02-tf2-py3/rootfs

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：chroot NGC rootfs → din_mmoe GPU 冒烟"
  echo

  echo "===== 0. 现状 ====="
  du -sh "$ROOTFS" 2>/dev/null
  ls "$ROOTFS/usr/local/bin/python"* 2>/dev/null | head -3
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  echo

  echo "===== 1. rootfs 内 python / tf / GPU ====="
  bash "$DIR/scripts/run_in_ngc_rootfs.sh" 'which python python3; python3 -V; python3 -c "import tensorflow as tf; print(\"tf\", tf.__version__, \"built_cuda\", tf.test.is_built_with_cuda()); print(\"gpus\", tf.config.list_physical_devices(\"GPU\"))" 2>&1 | tail -5' 2>&1 | tail -20
  echo

  echo "===== 2. din_mmoe GPU 前向（rootfs 内）====="
  bash "$DIR/scripts/run_in_ngc_rootfs.sh" 'cd /home/qch/scripts && python3 /home/qch/scripts/smoke_models.py mmoe' 2>&1 | tail -30
  echo "mmoe_rc=$?"
  echo

  echo "### 完成：NGC rootfs MMoE 冒烟"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
