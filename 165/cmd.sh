#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**（临时容器，跑完即删；不碰现有服务和容器）。
#   验证 LD_PRELOAD 的 litehost 能否拦到昇腾 aclrtSynchronize*：
#   起一个临时容器，把编好的 liblitehost.so 挂进去，LD_PRELOAD 后跑 acl_intercept_test.py。
#   三个 aclrtSynchronizeStream 调用，若 litehost 记到 stream_sync_calls>=1 即拦截生效。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
IMAGE=quay.io/ascend/vllm-ascend:v0.23.0-openeuler
LIBDIR=/home/qch/scripts/litehost_ascend
TEST="$DIR/pmu/acl_intercept_test.py"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 验证 litehost 能否拦昇腾同步调用（临时容器）"

  echo
  echo "== 0. 前置 =="
  ls -la "$LIBDIR/liblitehost.so" 2>/dev/null || { echo "!! 未找到昇腾版 liblitehost.so"; exit 2; }
  ls -la "$TEST" 2>/dev/null || { echo "!! 未找到测试脚本"; exit 2; }

  echo
  echo "== 1. 临时容器内测试 =="
  timeout 300 docker run --rm \
    --privileged --network=host --ipc=host \
    --security-opt label=disable --shm-size=64g \
    -e ASCEND_RT_VISIBLE_DEVICES=0 \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
    -v /usr/local/Ascend/add-ons:/usr/local/Ascend/add-ons:ro \
    -v "$LIBDIR":/lh:ro \
    -v "$DIR/pmu":/t:ro \
    --device=/dev/davinci0 --device=/dev/davinci_manager --device=/dev/devmm_svm --device=/dev/hisi_hdc \
    "$IMAGE" bash -lc '
      set -u
      echo "-- 确认 LD_PRELOAD 生效（ldd 视角）--"
      LD_PRELOAD=/lh/liblitehost.so ldd /lh/liblitehost.so 2>&1 | head -3
      echo "-- 跑测试 --"
      echo "===== A. 按名字加载（LD_PRELOAD 链生效）====="
      LD_PRELOAD=/lh/liblitehost.so ACL_LOAD_MODE=name python3 /t/acl_intercept_test.py 2>&1 | tail -20
      echo
      echo "===== B. 按绝对路径加载（绕过 preload 的对照）====="
      LD_PRELOAD=/lh/liblitehost.so ACL_LOAD_MODE=path python3 /t/acl_intercept_test.py 2>&1 | tail -16
    ' 2>&1 | tail -35

  echo
  echo "### 完成：临时容器已删除。日志在 $OUT"
} 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
