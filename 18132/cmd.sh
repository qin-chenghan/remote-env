#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。补跑 2048/2048 吞吐扫描：上一轮 MAXBS 取错成 200（应 87），
#   这次直接用 MAXBS=87 扫 conc（8/16/32/48/64/87），修正 sweep 表。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

LOGDIR=/home/qch/run_2048_fix
DONE=$LOGDIR/ALL_DONE

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：2048/2048 吞吐扫描（MAXBS=87 修正）"
  echo

  echo "===== 0. 清残留 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_throughput_sweep|qwen_maxbs' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_throughput_sweep' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints|qwen_' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 1. setsid 后台启动（MAXBS=87，conc 8/16/32/48/64/87）====="
  mkdir -p "$LOGDIR"
  rm -f "$DONE"
  # 先备份旧 sweep（200 那版）
  cp -f /home/qch/qwen_throughput/in2048_out2048/sweep.csv /home/qch/qwen_throughput/in2048_out2048/sweep_bs200.csv 2>/dev/null || true
  rm -f /home/qch/qwen_throughput/in2048_out2048/sweep.csv
  setsid nohup env MAXBS=87 IN_LEN=2048 OUT_LEN=2048 CONC_LIST="8 16 32 48 64 87" OUTDIR=/home/qch/qwen_throughput \
    bash "$DIR/scripts/qwen_throughput_sweep.sh" > "$LOGDIR/run.log" 2>&1 < /dev/null &
  echo $! > "$LOGDIR/run.pid"
  disown 2>/dev/null || true
  echo "started pid=$(cat "$LOGDIR/run.pid")"
  sleep 8
  tail -3 "$LOGDIR/run.log"
  echo

  echo "===== 2. 监控（60s 一行，结束即退）====="
  start=$(date +%s)
  while :; do
    now=$(date +%s); el=$((now - start))
    p=$(pgrep -f 'qwen_throughput_sweep|vllm.entrypoints' | head -1)
    phase=$(grep -aE '^##########|^### ' "$LOGDIR/run.log" 2>/dev/null | tail -1 | cut -c1-100)
    echo "[$(date -u +%H:%M:%SZ) +${el}s] proc=${p:-no} | ${phase:-（无阶段）}"
    [[ -f "$DONE" ]] && { echo "ALL_DONE"; break; }
    if [[ -z "$p" ]]; then echo "!! 进程不在"; break; fi
    [[ $el -ge 3600 ]] && { echo "!! MAX_WAIT"; break; }
    sleep 60
  done
  echo
  echo "===== run.log 尾 40 行 ====="
  tail -40 "$LOGDIR/run.log" 2>/dev/null
  echo
  echo "===== sweep csv (MAXBS=87) ====="
  cat /home/qch/qwen_throughput/in2048_out2048/sweep.csv 2>/dev/null
  echo "### 完成：2048/2048 吞吐修正"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
