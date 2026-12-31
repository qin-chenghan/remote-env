#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。Qwen3-0.6B 1024/1024 最大并发（同 128/128 的不动点法）。
#   预估：KV ~352k × 0.99 / 2048 ≈ 170。PROBE_SEQS=400（探针只要大于容量即可）。
#   输出 /home/qch/qwen_maxbs_1024/；setsid 后台 + 持续监控到结束。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

ODIR=/home/qch/qwen_maxbs_1024

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：Qwen 1024/1024 最大并发 + 监控"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  pgrep -af 'vllm.entrypoints|qwen_maxbs' | grep -v pgrep | head -4 || echo "(无残留)"
  echo "-- 清理残留 --"
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs_128' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs_128' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints|qwen_maxbs' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 1. setsid 后台启动 1024/1024 maxbs ====="
  mkdir -p "$ODIR"
  rm -f "$ODIR/done" "$ODIR/run.pid"
  setsid nohup env PORT=8848 IN_LEN=1024 OUT_LEN=1024 PROBE_SEQS=400 OUTDIR="$ODIR" \
    bash "$DIR/scripts/qwen_maxbs_128.sh" > "$ODIR/run.log" 2>&1 < /dev/null &
  echo $! > "$ODIR/run.pid"
  disown 2>/dev/null || true
  echo "started pid=$(cat "$ODIR/run.pid")"
  sleep 10
  tail -3 "$ODIR/run.log"
  echo

  echo "===== 2. 持续监控（结束即退）====="
  OUTDIR="$ODIR" bash "$DIR/scripts/monitor_qwen_maxbs.sh" 2>&1
  echo "monitor_rc=$?"
  echo

  echo "### 完成：1024/1024 maxbs"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
