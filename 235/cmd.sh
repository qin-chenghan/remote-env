#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。修正 BASE_DIR 后，清理冒烟目录，后台启动 base 9 case 采集。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
P=$H/scripts/litehost_perf
SRC="$DIR/payload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修正脚本 + 后台启动 base 9 case"
  echo

  echo "===== 1. 更新 base 脚本 ====="
  cp -f "$SRC/vllmBench_lite_base_235.sh" "$P/vllmBench_lite_base.sh"
  cp -f "$SRC/vllmBench_lite_base_235.sh" "$P/vllmBench_lite_base_235.sh"
  chmod +x "$P/vllmBench_lite_base.sh"
  grep -n "BASE_DIR=" "$P/vllmBench_lite_base.sh"
  grep -n "RUN_DIR=" "$P/vllmBench_lite_base.sh" | head -2

  echo
  echo "===== 2. 清理冒烟目录与旧目录 ====="
  rm -rf "$P/vllmBench/vllmBench"
  ls -la "$P/vllmBench" 2>/dev/null

  echo
  echo "===== 3. 预检 ====="
  ixsmi 2>/dev/null | grep -E "MiB /|GPU " | head -12
  pgrep -af "vllm|api_server" | head -5 || echo "无残留服务"

  echo
  echo "===== 4. 后台启动 base 9 case ====="
  TEST_ID="base_$(date +%Y%m%d_%H%M%S)"
  echo "TEST_ID=$TEST_ID CPU_RANGE=0-95,192-287"
  docker exec -d corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export TEST_ID=$TEST_ID
    export CPU_RANGE=0-95,192-287
    nohup bash ./vllmBench_lite_base.sh > /home/qch/scripts/litehost_perf/base_run.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 容器内进程 --"
  docker exec corex5-v0.23.0 bash -lc "pgrep -af 'vllmBench_lite_base|api_server' | head -5"
  echo "-- base_run.log 头部 --"
  docker exec corex5-v0.23.0 bash -lc "head -20 /home/qch/scripts/litehost_perf/base_run.log"

  echo
  echo "### 完成：base 9 case 已后台启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
