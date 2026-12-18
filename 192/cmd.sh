#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。等 GPU 显存释放后重启 torch_base 2case(128/2048, 2048/128, ITER=300)。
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
  echo "### 写入：等 GPU 显存释放 → 清 out2048 → 重启 torch 2case (ITER=$ITER)"

  echo
  echo "===== 1. 现状 ====="
  pgrep -af 'run_1219|vllmBench_lite_final|api_server|bench serve' | grep -v pgrep | head -5 || echo "无采集进程"
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,memory.total --format=csv,noheader 2>&1 | head -4

  echo
  echo "===== 2. 等显存空闲（每卡 free>=20GiB，最多 120s） ====="
  ok=0
  for i in $(seq 1 24); do
    free_min=$(/usr/local/corex/bin/ixsmi --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | tr -d ' ' | sort -n | head -1)
    echo "  try $i: min free = ${free_min:-?} MiB"
    if [ -n "$free_min" ] && [ "$free_min" -ge 20480 ]; then ok=1; break; fi
    sleep 5
  done
  echo "ok=$ok"
  if [ "$ok" != 1 ]; then
    echo "!! 显存未释放，停止。占用进程："
    /usr/local/corex/bin/ixsmi --query-compute-apps=pid,process_name,used_memory --format=csv 2>&1 | head -8
    ps aux | grep -E 'vllm|python3' | grep -v grep | head -8
    exit 1
  fi

  echo
  echo "===== 3. 清 out2048 并重启 ====="
  rm -rf "$TB/bs8_in128_out2048"
  echo "removed $TB/bs8_in128_out2048"
  ls "$TB" 2>/dev/null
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
echo "[torch2] restart2 ITER=$ITER $(date '+%F %T')" >> "$LOG"
docker exec "$CT" bash -lc "cd $D && CASES_FILE=$CASES SKIP_EXISTING=1 TEST_ID=1219-final-torch-base_20261217_174757 PROFILE_ACTIVE_ITERATIONS=$ITER bash ./vllmBench_lite_final_torch_base.sh" >> "$LOG" 2>&1
echo "[torch2] done rc=$? $(date '+%F %T')" >> "$LOG"
SCRIPT
  chmod +x "$DRV"
  export TORCH_ITER="$ITER"
  setsid nohup bash "$DRV" >/dev/null 2>&1 < /dev/null &
  sleep 15
  echo "-- 进程 --"
  pgrep -af 'run_1219_torch2|vllmBench_lite_final|api_server' | grep -v pgrep | head -5
  echo "-- 日志尾 --"
  tail -10 "$LOG"
  echo "进度: docker exec $CT bash -lc 'tail -f $LOG'"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
