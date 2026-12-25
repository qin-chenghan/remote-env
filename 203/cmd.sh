#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。后台启动 203 串行链：opt 冒烟（128/128）→ base 9case → opt 9case。
#       结果写到 /home/qch/scripts/litehost_perf/vllmBench-final/；链日志 chain_203_<stamp>.log。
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
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：后台启动 203 base→opt 串行链"
  echo

  echo "===== 1. 旧 dockerd + 容器 ====="
  [ -f /tmp/docker-old-daemon.json ] || echo '{"data-root": "/home/docker"}' > /tmp/docker-old-daemon.json
  if ! $DOLD info >/dev/null 2>&1; then
    nohup dockerd --config-file=/tmp/docker-old-daemon.json -H unix:///var/run/docker-old.sock \
      --pidfile=/var/run/docker-old.pid --exec-root=/tmp/docker-old-exec \
      --iptables=false --ip-forward=false --bridge=none >/tmp/dockerd-old.log 2>&1 &
    sleep 6
  fi
  $DOLD start $CT 2>/dev/null || true
  sleep 3
  $DOLD ps --format '{{.Names}}\t{{.Status}}' | head -3

  echo
  echo "===== 2. 部署脚本 ====="
  cp -f "$DIR/payload/vllmBench_lite_opt_203.sh" "$P/vllmBench_lite_opt.sh"
  chmod +x "$P/vllmBench_lite_opt.sh"
  bash -n "$P/vllmBench_lite_opt.sh" && echo "opt syntax OK"
  ls -la $P/vllmBench_lite_final_base.sh $P/vllmBench_lite_opt.sh
  grep -n '^BASE_DIR=\|^PREFIX=\|^HOST_PATH=\|^MIMALLOC=' $P/vllmBench_lite_opt.sh | head -6

  echo
  echo "===== 3. 预检 ====="
  ixsmi 2>/dev/null | grep -E "MiB /" | head -4
  $DOLD exec $CT bash -lc "ss -lnt 2>/dev/null | grep 8848 || echo '8848 free'; pgrep -af 'vllmBench|api_server' | head -3 || true"

  echo
  echo "===== 4. 后台启动串行链（容器内 nohup） ====="
  cp -f "$DIR/payload/chain_203_base_opt.sh" "$P/chain_203_base_opt.sh"
  chmod +x "$P/chain_203_base_opt.sh"
  $DOLD exec -d $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /opt/corex311/bin/activate
    nohup bash $P/chain_203_base_opt.sh > $P/chain_203_nohup.log 2>&1 &
    echo started
  " 2>&1
  sleep 15
  echo "-- 进程 --"
  $DOLD exec $CT bash -lc "ps -eo pid,cmd | grep -E 'chain_203|vllmBench_lite|api_server' | grep -v grep | head -4"
  echo "-- 链日志头 --"
  $DOLD exec $CT bash -lc "ls -t $P/chain_203_*.log 2>/dev/null | head -1 | xargs -r tail -8"

  echo
  echo "### 完成：203 串行链已后台启动"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
