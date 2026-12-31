#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。修 chroot 两个问题后重跑 MMoE GPU 冒烟：
#   - 宿主 libcuda 是符号链接 → 用 cp -L 拷实体
#   - 去掉了 env -i（清了环境后 random_device 报 /dev/urandom 不可用）→ 改保留环境
#   - 补挂 /dev/shm /dev/pts
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：chroot NGC rootfs → din_mmoe GPU 冒烟（修 cp -L / env）"
  echo

  echo "===== 1. rootfs 内 python / tf / GPU ====="
  bash "$DIR/scripts/run_in_ngc_rootfs.sh" 'python3 -V; python3 -c "import tensorflow as tf; print(\"tf\", tf.__version__, \"built_cuda\", tf.test.is_built_with_cuda()); print(\"gpus\", tf.config.list_physical_devices(\"GPU\"))" 2>&1 | tail -5' 2>&1 | tail -25
  echo

  echo "===== 2. din_mmoe GPU 前向（rootfs 内）====="
  bash "$DIR/scripts/run_in_ngc_rootfs.sh" 'cd /home/qch/scripts && python3 /home/qch/scripts/smoke_models.py mmoe' 2>&1 | tail -30
  echo "mmoe_rc=$?"
  echo

  echo "### 完成：NGC rootfs MMoE 冒烟（修后）"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
