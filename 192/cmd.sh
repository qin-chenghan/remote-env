#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。清理之前 9case 没采完的残留数据；打印 2case 采集进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
IX=$D/vllmBench-final/1219-final-ixsys-base_20261217_183401
TB=$D/vllmBench-final/1219-final-torch-base_20261217_174757

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：清理未采完的残留 + 查 2case 进度"

  echo
  echo "===== 1. 清理前清单 ====="
  echo "--- ixsys-base ---"
  ls -la "$IX" 2>/dev/null
  du -sh "$IX"/* 2>/dev/null
  echo "--- torch-base ---"
  ls -la "$TB" 2>/dev/null
  du -sh "$TB"/* 2>/dev/null

  echo
  echo "===== 2. 清理未采完残留 ====="
  # ixsys: partial 目录
  for p in "$IX"/*.partial_*; do
    [ -e "$p" ] || continue
    echo "rm -rf $p"; rm -rf "$p"
  done
  # torch: 上次 OOM 的空 trace case 目录（无 trace 文件）
  if [ -d "$TB/bs8_in128_out2048" ]; then
    n=$(find "$TB/bs8_in128_out2048/trace" -name '*.pt.trace.json*' 2>/dev/null | wc -l | tr -d ' ')
    if [ "$n" -eq 0 ]; then echo "rm -rf $TB/bs8_in128_out2048 (trace=0)"; rm -rf "$TB/bs8_in128_out2048"; fi
  fi
  echo "--- 清理后 ---"
  ls "$IX" 2>/dev/null; ls "$TB" 2>/dev/null
  du -sh "$IX" "$TB" 2>/dev/null
  df -h /home | tail -1

  echo
  echo "===== 3. 2case 采集进度 ====="
  tail -18 "$D/final_base_run.log" 2>/dev/null
  pgrep -af 'run_1219_2case|vllmBench_lite_final|api_server|/usr/local/corex/bin/ixsys|bench serve' | grep -v pgrep | head -6 || echo "无采集进程"
  echo "--- monitor ---"
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  date '+%F %T'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
