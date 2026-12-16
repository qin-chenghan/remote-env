#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。挪 litehost_perf -> /home/qch/scripts；保存原版；部署 192 base 脚本；dry-run。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：挪目录 + 保存原版 + 部署 base 脚本"

  echo
  echo "===== 1. 挪 litehost_perf -> /home/qch/scripts ====="
  mkdir -p /home/qch/scripts
  if [ -d /home/qch/env/litehost_perf ] && [ ! -e /home/qch/scripts/litehost_perf ]; then
    mv /home/qch/env/litehost_perf /home/qch/scripts/litehost_perf && echo "moved OK"
  elif [ -d /home/qch/scripts/litehost_perf ]; then
    echo "已在 /home/qch/scripts/litehost_perf"
  else
    echo "ERROR: 找不到 litehost_perf"; exit 3
  fi
  D=/home/qch/scripts/litehost_perf
  ls -ld "$D"

  echo
  echo "===== 2. 保存原版 vllmBench_lite.sh 为参考 ====="
  if [ -f "$D/vllmBench_lite.sh" ] && [ ! -f "$D/vllmBench_lite_orig.sh" ]; then
    cp -a "$D/vllmBench_lite.sh" "$D/vllmBench_lite_orig.sh"
    echo "已保存原版 -> $D/vllmBench_lite_orig.sh"
  fi
  ls -l "$D"/vllmBench_lite*.sh

  echo
  echo "===== 3. 部署 192 base 脚本 ====="
  SRC="$DIR/vllmBench_lite_base.sh"
  [ -f "$SRC" ] || { echo "ERROR: 仓库里没有 $SRC"; exit 4; }
  cp -f "$SRC" "$D/vllmBench_lite_base.sh"
  chmod +x "$D/vllmBench_lite_base.sh"
  ls -l "$D/vllmBench_lite_base.sh"

  echo
  echo "===== 4. 检查 liblitehost.so 架构（zip 来自 184=aarch64，可能是 arm 的）====="
  file "$D/liblitehost.so" 2>&1
  echo "-- 构建工具 + 源码 --"
  command -v gcc g++ make 2>/dev/null
  ls -l "$D/Makefile" "$D/litehost.c" "$D/liblitehost.wrappers.cpp" "$D/build_corex.py" 2>/dev/null

  echo
  echo "===== 5. dry-run base 脚本（用容器里的 /opt/corex311 不能直接跑宿主的python，先看宿主可否）====="
  echo "-- /opt/corex311 在宿主是否存在? --"; ls -ld /opt/corex311 2>&1 | head -1
  echo "-- dry-run(容器内) --"
  docker exec corex5-py311 bash -lc "cd $D && HOST_DRY_RUN=1 TEST_ID=dryrun_base bash ./vllmBench_lite_base.sh" 2>&1 | tail -15
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
