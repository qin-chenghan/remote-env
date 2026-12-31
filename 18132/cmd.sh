#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。清理 18132 上之前 NGC 下载的残留（/home/qch/ngc_tf 全部），
#   停旧 fetch 进程；不动 /home/qch/transfer 里用户正在传的 tar。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：清理 NGC 下载残留"
  echo

  echo "===== 0. 清理前 ====="
  du -sh /home/qch/ngc_tf 2>/dev/null || echo "(无 ngc_tf)"
  ls -la /home/qch/ngc_tf/25.02-tf2-py3 2>/dev/null | head -8
  echo "-- 进程 --"
  pgrep -af 'fetch_ngc_tf' | grep -v pgrep | head -3 || echo "(无 fetch 进程)"
  echo "-- transfer 现状（不删，只看）--"
  ls -la /home/qch/transfer/ 2>/dev/null | tail -5
  df -h / | tail -1
  echo

  echo "===== 1. 停 fetch 进程 ====="
  for p in $(pgrep -f 'fetch_ngc_tf' 2>/dev/null); do echo "kill $p"; kill "$p" 2>/dev/null || true; done
  sleep 1
  for p in $(pgrep -f 'fetch_ngc_tf' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'fetch_ngc_tf' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 2. 删除 /home/qch/ngc_tf（之前下的层/半成品）====="
  rm -rf /home/qch/ngc_tf 2>/dev/null || true
  ls -d /home/qch/ngc_tf 2>/dev/null && echo "!! 仍存在" || echo "已删除 /home/qch/ngc_tf"
  echo "-- 其它相关残留 --"
  ls -d /home/qch/ngc* /home/qch/wheels-tf-gpu 2>/dev/null || echo "(无其它)"
  echo

  echo "===== 3. 清理后 ====="
  du -sh /home/qch/* 2>/dev/null | sort -rh | head -10
  df -h / | tail -1
  echo
  echo "### 完成：清理 NGC 残留"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
