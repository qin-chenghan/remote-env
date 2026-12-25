#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。修 opt 脚本 VLLM_HOST_OPT_ARENA_MAX_REQS 未定义（set -u 退出）→ 重新部署 → 后台启动串行链。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

DOLD="docker -H unix:///var/run/docker-old.sock"
CT=corex5-py311
P=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修 opt 脚本 + 重新后台启动 base→opt 串行链"
  echo

  echo "===== 1. 部署脚本 ====="
  cp -f "$DIR/payload/vllmBench_lite_opt_203.sh" "$P/vllmBench_lite_opt.sh"
  cp -f "$DIR/payload/chain_203_base_opt.sh" "$P/chain_203_base_opt.sh"
  chmod +x "$P/vllmBench_lite_opt.sh" "$P/chain_203_base_opt.sh"
  bash -n "$P/vllmBench_lite_opt.sh" && bash -n "$P/chain_203_base_opt.sh" && echo "syntax OK"
  grep -n 'VLLM_HOST_OPT_ARENA_MAX_REQS=' "$P/vllmBench_lite_opt.sh" | head -2

  echo
  echo "===== 2. 清旧 smoke 目录 + 预检 ====="
  rm -rf $P/vllmBench-final/opt-smoke_* $P/vllmBench-final/dbg-smoke_*
  ls -la $P/vllmBench-final/ 2>/dev/null
  ixsmi 2>/dev/null | grep -E "MiB /" | head -4
  $DOLD exec $CT bash -lc "ss -lnt 2>/dev/null | grep 8848 || echo '8848 free'"

  echo
  echo "===== 3. 后台启动串行链 ====="
  $DOLD exec -d $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /opt/corex311/bin/activate
    nohup bash $P/chain_203_base_opt.sh > $P/chain_203_nohup.log 2>&1 &
    echo started
  " 2>&1
  sleep 20
  echo "-- 链日志头 --"
  $DOLD exec $CT bash -lc "ls -t $P/chain_203_*.log 2>/dev/null | head -1 | xargs -r tail -10"

  echo
  echo "### 完成：串行链已重新启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
