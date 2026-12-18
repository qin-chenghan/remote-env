#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。停掉 192 所有采集与监控进程；清理失败的 out2048 目录；保留成功数据。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
TB=$D/vllmBench-final/1219-final-torch-base_20261217_174757
IX=$D/vllmBench-final/1219-final-ixsys-base_20261217_183401

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停掉所有采集/监控；清理失败目录"

  echo
  echo "===== 1. 停止采集与监控 ====="
  pkill -f monitor_1219_base.sh 2>/dev/null || true
  pkill -f run_1219_torch2.sh 2>/dev/null || true
  pkill -f run_1219_2case.sh 2>/dev/null || true
  pkill -f run_1219_base.sh 2>/dev/null || true
  pkill -f vllmBench_lite_final 2>/dev/null || true
  sleep 1
  pkill -f "vllm.entrypoints.cli.main bench serve" 2>/dev/null || true
  pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null || true
  pkill -f "/usr/local/corex/bin/ixsys" 2>/dev/null || true
  sleep 3
  if pgrep -f 'vllmBench_lite_final|api_server|bench serve|/usr/local/corex/bin/ixsys|run_1219|monitor_1219' | grep -v pgrep >/dev/null 2>&1; then
    sleep 4
    pkill -9 -f 'vllmBench_lite_final|vllm.entrypoints.openai.api_server|vllm.entrypoints.cli.main bench serve|/usr/local/corex/bin/ixsys|run_1219|monitor_1219' 2>/dev/null || true
  fi
  sleep 2
  echo "--- 残留 ---"
  pgrep -af 'run_1219|vllmBench_lite_final|api_server|bench serve|ixsys|monitor_1219' | grep -v pgrep | head -6 || echo "无残留"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"

  echo
  echo "===== 2. 清理失败目录 ====="
  echo "--- torch-base 现有 ---"
  ls -la "$TB" 2>/dev/null
  du -sh "$TB"/bs8_* 2>/dev/null
  if [ -d "$TB/bs8_in128_out2048" ]; then
    echo "rm -rf $TB/bs8_in128_out2048"
    rm -rf "$TB/bs8_in128_out2048"
  fi
  echo "--- torch-base 清理后 ---"
  ls "$TB" 2>/dev/null
  du -sh "$TB" 2>/dev/null
  echo "--- ixsys-base 现有 ---"
  ls -la "$IX" 2>/dev/null
  du -sh "$IX"/bs8_* 2>/dev/null
  echo "--- ixsys-base 有无 partial/不完整 ---"
  ls -d "$IX"/*.partial_* 2>/dev/null || echo "无 partial"
  for d in "$IX"/bs8_*; do
    [ -d "$d" ] || continue
    n=$(ls "$d"/*.ixsys.ptrace 2>/dev/null | wc -l | tr -d ' ')
    j=$(ls "$d"/*.json 2>/dev/null | wc -l | tr -d ' ')
    echo "  $(basename "$d"): ptrace=$n json=$j"
  done

  echo
  echo "===== 3. 最终状态 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  df -h /home | tail -1
  du -sh "$D/vllmBench-final"/* 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
