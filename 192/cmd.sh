#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。排队 torch_base 剩余 case：等 ixsys_base 结束后自动续跑（SKIP_EXISTING=1, PROFILE_ACTIVE_ITERATIONS=1000 防 OOM）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
WR=/tmp/run_1219_torch_remain.sh
LOG=$D/final_base_run.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：排队 torch_base 剩余 case（等 ixsys_base 结束后，ACTIVE_ITERATIONS=1000）"

  echo
  echo "===== 1. 当前状态 ====="
  tail -8 "$LOG" 2>/dev/null
  pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | grep -v pgrep | head -4 || echo "无采集进程"
  free -g | head -2

  echo
  echo "===== 2. 排队续跑 torch_base 剩余 case ====="
  if pgrep -f 'run_1219_torch_remain' >/dev/null 2>&1; then
    echo "已在排队: $(pgrep -af run_1219_torch_remain | grep -v pgrep | head -2)"
  else
    cat > "$WR" <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
LOG=$D/final_base_run.log
echo "[torch_remain] waiting ixsys_base end $(date '+%F %T')" >> "$LOG"
for i in $(seq 1 2880); do
  pgrep -f 'vllmBench_lite_final_ixsys_base.sh' >/dev/null 2>&1 || break
  sleep 10
done
if pgrep -f 'vllmBench_lite_final_ixsys_base.sh' >/dev/null 2>&1; then
  echo "[torch_remain] WARN: ixsys_base still running after 8h, abort" >> "$LOG"
  exit 1
fi
sleep 30
echo "[torch_remain] ixsys_base ended, start torch_base remain $(date '+%F %T')" >> "$LOG"
free -g | head -2 >> "$LOG"
docker exec "$CT" bash -lc "cd $D && TEST_ID=1219-final-torch-base_20261217_174757 SKIP_EXISTING=1 PROFILE_ACTIVE_ITERATIONS=1000 bash ./vllmBench_lite_final_torch_base.sh" >> "$LOG" 2>&1
rc=$?
echo "[torch_remain] done rc=$rc $(date '+%F %T')" >> "$LOG"
SCRIPT
    chmod +x "$WR"
    setsid nohup bash "$WR" >/dev/null 2>&1 < /dev/null &
    sleep 3
    echo "已排队: $(pgrep -af run_1219_torch_remain | grep -v pgrep | head -2)"
  fi

  echo
  echo "===== 3. 监控尾部 ====="
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
