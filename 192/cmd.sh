#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 torch_base 第 3 个 case(out2048) 无 trace 的原因 + ixsys_base 进度。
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
  echo "### 只读：torch_base out2048 无 trace 诊断 + ixsys_base 进度"

  echo
  echo "===== 1. server_bs8_in128_out2048.log 里 Profiler 相关 ====="
  TB=$(ls -d "$D"/vllmBench-final/1219-final-torch-base_* 2>/dev/null | head -1)
  grep -anE "Profiler|profiler|Traceback|Error|ERROR|Exception|Killed|OOM|out of memory" "$TB/logs/server_bs8_in128_out2048.log" 2>/dev/null | head -40

  echo
  echo "===== 2. bench.log(out2048) 尾部 ====="
  tail -30 "$TB/bs8_in128_out2048/bench.log" 2>/dev/null

  echo
  echo "===== 3. trace 写去哪了（18:15 后新建的 pt.trace.json*）====="
  find /home /tmp -xdev -newermt '2026-12-17 18:15:00' -name '*.pt.trace.json*' 2>/dev/null | head -20
  echo "--- 当前 trace 目录内容 ---"
  ls -la "$TB/bs8_in128_out2048/trace" 2>/dev/null
  echo "--- 整个 TB 目录 ---"
  du -sh "$TB"/* 2>/dev/null

  echo
  echo "===== 4. dmesg 尾部 / 内存 / 磁盘 ====="
  dmesg 2>/dev/null | tail -15
  df -h /home /tmp | tail -3
  free -g | head -2

  echo
  echo "===== 5. 前两个成功 case 的 profiler 行对比 ====="
  grep -anE "Profiler started|Profiler stopped|profiler_out|torch_profiler" "$TB/logs/server_bs8_in128_out128.log" 2>/dev/null | head -10
  echo "--- out1024 ---"
  grep -anE "Profiler started|Profiler stopped|profiler_out|torch_profiler" "$TB/logs/server_bs8_in128_out1024.log" 2>/dev/null | head -10

  echo
  echo "===== 6. 当前 ixsys_base 进度 ====="
  tail -20 "$D/final_base_run.log" 2>/dev/null
  du -sh "$D"/vllmBench-final/1219-final-ixsys-base_* 2>/dev/null
  pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | grep -v pgrep | head -4 || echo "无采集进程"
  tail -3 "$D/monitor_1219.log" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
