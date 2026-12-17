#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。等 opt 冒烟(128/128)完成 + 逐项确认优化点使能证据。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
L=$D/opt_smoke.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：opt 冒烟完成 + 优化点证据"

  echo
  echo "===== 1. 等待完成（最多 300s）====="
  done_flag=0
  for i in $(seq 1 30); do
    if grep -q '全部完成' "$L" 2>/dev/null; then done_flag=1; break; fi
    if ! docker exec "$CT" bash -lc "pgrep -f vllmBench_lite_opt >/dev/null" 2>/dev/null; then echo "进程已退出"; break; fi
    sleep 10
  done
  echo "done_flag=$done_flag ($(date -u +%H:%M:%S))"

  echo
  echo "===== 2. 冒烟日志尾 ====="
  tail -25 "$L" 2>/dev/null

  echo
  echo "===== 3. server.log 优化点证据 ====="
  R=$(ls -dt "$D"/vllmBench/opt-smoke_* 2>/dev/null | head -1)
  echo "RUN_DIR=$R"
  echo "-- host_opt (active/mode) --"
  grep -aE 'host_opt|host-opt|active=|inputs|arena|bookkeeping|positions|metadata' "$R/logs/server.log" 2>/dev/null | grep -iE 'host|active|arena' | head -8
  echo "-- 插件 --"
  grep -aE 'PREFILL_FUSE|QKKV_FUSE|plugin enabled' "$R/logs/server.log" 2>/dev/null | head -6
  echo "-- torch fastpath --"
  grep -aE 'torch_module_attr|attr_fastpath|slot_native' "$R/logs/server.log" 2>/dev/null | head -4
  echo "-- hugetext reports --"
  ls "$R/hugetext" 2>/dev/null | wc -l; ls "$R/hugetext" 2>/dev/null | head -3
  echo "-- mimalloc / MALLOCSTATS --"
  grep -aE 'mimalloc|MALLOCSTATS|purge' "$R/logs/server.log" 2>/dev/null | head -3
  echo "-- sample_logits_cudagraph / compact_greedy --"
  grep -aE 'compact_greedy|sample_logits_cudagraph|sample_logits' "$R/logs/server.log" 2>/dev/null | head -5
  echo "-- 错误/警告 --"
  grep -aE 'ERROR|FATAL|Traceback|not available|fallback|disabled' "$R/logs/server.log" 2>/dev/null | head -8

  echo
  echo "===== 4. 结果 json + summary ====="
  cat "$R/bs8_in128_out128.json" 2>/dev/null | head -c 600; echo
  echo "-- host report (若 lite 生效) --"
  head -12 "$R/host_summary/report.txt" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
