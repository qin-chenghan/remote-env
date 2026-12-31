#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。用已测出的 max bs 做「最大吞吐」扫描：
#   Qwen 128/128（max_num_seqs=1360）扫 conc 64..1360；
#   Qwen 1024/1024（max_num_seqs=173）扫 conc 16..173；
#   BERT 3 个 seq（极限点 2851/1425/712）扫 batch 曲线。
#   setsid 后台 + 持续监控到结束（每 60s 一行，ALL_DONE 即退）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

LOGDIR=/home/qch/throughput_run
DONE=$LOGDIR/ALL_DONE
MAX_WAIT="${MAX_WAIT:-7200}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：最大吞吐扫描（Qwen 128/128 + 1024/1024 + BERT）"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  pgrep -af 'vllm.entrypoints|qwen_throughput|bert_throughput' | grep -v pgrep | head -4 || echo "(无残留)"
  echo "-- 清理残留 --"
  for p in $(pgrep -f 'vllm.entrypoints|qwen_throughput_sweep|bert_throughput_sweep|run_throughput_all' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_throughput_sweep|bert_throughput_sweep|run_throughput_all' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints|throughput' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 1. setsid 后台启动吞吐扫描 ====="
  mkdir -p "$LOGDIR"
  rm -f "$DONE"
  setsid nohup bash "$DIR/scripts/run_throughput_all.sh" > "$LOGDIR/run.log" 2>&1 < /dev/null &
  echo $! > "$LOGDIR/run.pid"
  disown 2>/dev/null || true
  echo "started pid=$(cat "$LOGDIR/run.pid")"
  sleep 10
  tail -5 "$LOGDIR/run.log"
  echo

  echo "===== 2. 持续监控（60s 一行，结束即退）====="
  start=$(date +%s)
  while :; do
    now=$(date +%s); el=$((now - start))
    p=$(pgrep -f 'run_throughput_all|qwen_throughput_sweep|bert_throughput_sweep|vllm.entrypoints' | head -1)
    phase=$(grep -aE '^=====|^##########|^### ' "$LOGDIR/run.log" 2>/dev/null | tail -1 | cut -c1-100)
    echo "[$(date -u +%H:%M:%SZ) +${el}s] proc=${p:-no} | ${phase:-（无阶段）}"
    [[ -f "$DONE" ]] && { echo "ALL_DONE $(cat "$DONE")"; break; }
    if [[ -z "$p" ]]; then echo "!! 进程不在且无 ALL_DONE"; break; fi
    [[ $el -ge $MAX_WAIT ]] && { echo "!! MAX_WAIT=${MAX_WAIT}s"; break; }
    sleep 60
  done

  echo
  echo "===== run.log 尾 60 行 ====="
  tail -60 "$LOGDIR/run.log" 2>/dev/null
  echo
  echo "===== sweep csv ====="
  for f in /home/qch/qwen_throughput/in128_out128/sweep.csv /home/qch/qwen_throughput/in1024_out1024/sweep.csv /home/qch/bert_throughput/sweep.csv; do
    echo "--- $f"; cat "$f" 2>/dev/null
  done
  echo
  echo "### 完成：吞吐扫描"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
