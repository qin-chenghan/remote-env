#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。清理失败的 torch out2048 目录；后台重跑 192 torch_base 的 2case(128/2048, 2048/128)，降低 profiler 迭代数。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
TB=$D/vllmBench-final/1219-final-torch-base_20261217_174757
CASES=$D/cases_2.txt
LOG=$D/final_base_run.log
DRV=/tmp/run_1219_torch2.sh
ITER="${TORCH_ITER:-300}"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：清理失败 torch out2048；后台重跑 torch_base 2case (ITER=$ITER)"

  echo
  echo "===== 1. 上次 torch 失败原因（只读 grep） ====="
  SL=$TB/logs/server_bs8_in128_out2048.log
  ls -la "$SL" 2>/dev/null
  grep -anE "Out of memory|oom|Killed|Profiler started|Profiler stopped|Stopping profiler|ERROR" "$SL" 2>/dev/null | head -15
  dmesg 2>/dev/null | grep -i "out of memory" | tail -3

  echo
  echo "===== 2. 清理失败的 torch out2048 目录 ====="
  ls -la "$TB" 2>/dev/null
  if [ -d "$TB/bs8_in128_out2048" ]; then
    n=$(find "$TB/bs8_in128_out2048/trace" -name '*.pt.trace.json*' 2>/dev/null | wc -l | tr -d ' ')
    echo "bs8_in128_out2048 trace files=$n"
    rm -rf "$TB/bs8_in128_out2048"
    echo "removed $TB/bs8_in128_out2048"
  fi
  echo "--- 清理后 ---"
  ls "$TB" 2>/dev/null
  du -sh "$TB" 2>/dev/null
  df -h /home | tail -1

  echo
  echo "===== 3. 后台启动 torch_base 2case ====="
  printf '128 2048\n2048 128\n' > "$CASES"
  cat "$CASES"
  if pgrep -af 'vllmBench_lite_final|api_server|run_1219' | grep -v pgrep >/dev/null 2>&1; then
    echo "已有采集/服务在跑，不启动："
    pgrep -af 'vllmBench_lite_final|api_server|run_1219' | grep -v pgrep | head -5
  else
    cat > "$DRV" <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
CASES=$D/cases_2.txt
LOG=$D/final_base_run.log
ITER=${TORCH_ITER:-300}
echo "[torch2] start ITER=$ITER $(date '+%F %T')" >> "$LOG"
docker exec "$CT" bash -lc "cd $D && CASES_FILE=$CASES SKIP_EXISTING=1 TEST_ID=1219-final-torch-base_20261217_174757 PROFILE_ACTIVE_ITERATIONS=$ITER bash ./vllmBench_lite_final_torch_base.sh" >> "$LOG" 2>&1
echo "[torch2] done rc=$? $(date '+%F %T')" >> "$LOG"
SCRIPT
    chmod +x "$DRV"
    export TORCH_ITER="$ITER"
    setsid nohup bash "$DRV" >/dev/null 2>&1 < /dev/null &
    sleep 12
    echo "-- 进程 --"
    pgrep -af 'run_1219_torch2|vllmBench_lite_final|api_server' | grep -v pgrep | head -5
    echo "-- 日志尾 --"
    tail -12 "$LOG"
  fi

  echo
  echo "===== 4. 状态 ====="
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  date '+%F %T'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
