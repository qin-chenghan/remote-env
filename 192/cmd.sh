#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。停掉当前 torch 2case 重跑、清理 out2048 目录，重新后台启动（ITER=300）。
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
  echo "### 写入：停掉当前 torch 重跑，清 out2048，重新启动 (ITER=$ITER)"

  echo
  echo "===== 1. 停止当前采集 ====="
  pkill -f run_1219_torch2.sh 2>/dev/null || true
  pkill -f vllmBench_lite_final_torch_base.sh 2>/dev/null || true
  sleep 1
  pkill -f "vllm.entrypoints.cli.main bench serve" 2>/dev/null || true
  pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null || true
  sleep 3
  if pgrep -f 'vllmBench_lite_final|api_server|bench serve' | grep -v pgrep >/dev/null 2>&1; then
    sleep 5
    pkill -9 -f 'vllmBench_lite_final|vllm.entrypoints.openai.api_server|vllm.entrypoints.cli.main bench serve' 2>/dev/null || true
  fi
  sleep 2
  echo "--- 残留 ---"
  pgrep -af 'run_1219_torch2|vllmBench_lite_final|api_server|bench serve' | grep -v pgrep | head -5 || echo "无残留"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"

  echo
  echo "===== 2. 清理 out2048 ====="
  ls -la "$TB" 2>/dev/null
  rm -rf "$TB/bs8_in128_out2048"
  echo "removed $TB/bs8_in128_out2048"
  ls "$TB" 2>/dev/null
  du -sh "$TB" 2>/dev/null
  df -h /home | tail -1

  echo
  echo "===== 3. 重新启动 torch 2case ====="
  printf '128 2048\n2048 128\n' > "$CASES"
  cat "$CASES"
  cat > "$DRV" <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
CASES=$D/cases_2.txt
LOG=$D/final_base_run.log
ITER=${TORCH_ITER:-300}
echo "[torch2] restart ITER=$ITER $(date '+%F %T')" >> "$LOG"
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
  echo "进度: docker exec $CT bash -lc 'tail -f $LOG'"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
