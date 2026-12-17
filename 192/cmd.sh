#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 torch_base FAILED=1 原因 + ixsys_base 进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：torch_base FAILED=1 诊断 + ixsys_base 进度"

  echo
  echo "===== 1. final_base_run.log 全文（torch 部分）====="
  sed -n '1,120p' "$D/final_base_run.log" 2>/dev/null

  echo
  echo "===== 2. torch-base 结果目录 ====="
  TB=$(ls -d "$D"/vllmBench-final/1219-final-torch-base_* 2>/dev/null | head -1)
  echo "TB=$TB"
  ls -la "$TB" 2>/dev/null
  echo "--- 各 case 目录内容 ---"
  for d in "$TB"/bs8_*; do
    echo "-- $(basename $d) --"
    ls -la "$d" 2>/dev/null | head -12
    echo "trace: $(ls "$d"/trace/*.pt.trace.json* 2>/dev/null | wc -l | tr -d ' ') files, $(du -sh "$d/trace" 2>/dev/null | cut -f1)"
  done

  echo
  echo "===== 3. torch-base logs 目录 + server log 尾部 ====="
  ls -la "$TB"/logs 2>/dev/null
  for f in "$TB"/logs/server_*.log; do
    echo "-- $(basename $f) ($(wc -l < "$f") lines) --"
    tail -30 "$f" 2>/dev/null
  done

  echo
  echo "===== 4. torch-base 的 config/manifest ====="
  cat "$TB"/config.txt 2>/dev/null
  echo "--- manifest ---"
  cat "$TB"/manifest.txt 2>/dev/null

  echo
  echo "===== 5. 当前 ixsys_base 进度 ====="
  tail -25 "$D/final_base_run.log" 2>/dev/null
  ls -d "$D"/vllmBench-final/1219-final-ixsys-base_* 2>/dev/null
  du -sh "$D"/vllmBench-final/1219-final-ixsys-base_* 2>/dev/null
  pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | grep -v pgrep | head -4 || echo "无采集进程"
  echo "--- monitor tail ---"
  tail -5 "$D/monitor_1219.log" 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
