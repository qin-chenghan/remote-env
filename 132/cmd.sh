#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：部署 V4.1 适配文件到 /home/qch/moe-offload，打补丁，构建，跑 CHECK_ONLY。
#       （构建会写入 /home/qch/moe-offload/work 和 fork 的 _build_info/_cann_ops_custom/.so）
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 部署 V4.1 适配 + 补丁 + 构建 + CHECK_ONLY"
  echo

  echo "== 1. 部署适配文件到 $WORK =="
  mkdir -p "$WORK"
  cp -f "$SRC/apply_v41_patch.py" "$SRC/setup_build.sh" "$SRC/run_cpu_moe_v41.sh" "$WORK/"
  chmod +x "$WORK/setup_build.sh" "$WORK/run_cpu_moe_v41.sh"
  ls -la "$WORK" | head -15

  echo
  echo "== 2. 应用 V4.1 补丁（幂等） =="
  python3 "$WORK/apply_v41_patch.py" "$WORK/vllm-ascend" 2>&1
  git -C "$WORK/vllm-ascend" diff --stat 2>&1 | tail -5

  echo
  echo "== 3. 容器 cpu_moe 内构建（setup_build.sh） =="
  timeout 1800 docker exec cpu_moe bash /home/qch/moe-offload/setup_build.sh 2>&1 | tail -80
  echo "build_rc=${PIPESTATUS[0]}"

  echo
  echo "== 4. CHECK_ONLY 自检（run_cpu_moe_v41.sh） =="
  timeout 180 docker exec cpu_moe bash -lc 'CPU_MOE_CHECK_ONLY=1 bash /home/qch/moe-offload/run_cpu_moe_v41.sh' 2>&1 | tail -60
  echo "check_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：V4.1 适配部署 + 构建 + CHECK_ONLY"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
