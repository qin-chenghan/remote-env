#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。停掉当前 9case 采集；改为只采 128/2048（decode）与 2048/128（prefill）两个 case（ixsys_base + torch_base）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
CASES=$D/cases_2.txt
LOG=$D/final_base_run.log
DRV=/tmp/run_1219_2case.sh
IX="1219-final-ixsys-base_20261217_183401"
TB="1219-final-torch-base_20261217_174757"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停止 9case 采集，改为 128/2048 + 2048/128 两 case（ixsys_base+torch_base）"

  echo
  echo "===== 1. 停止当前采集 ====="
  pkill -f run_1219_torch_remain.sh 2>/dev/null || true
  pkill -f run_1219_base.sh 2>/dev/null || true
  sleep 1
  pkill -f vllmBench_lite_final_ixsys_base.sh 2>/dev/null || true
  pkill -f vllmBench_lite_final_torch_base.sh 2>/dev/null || true
  pkill -f "vllm.entrypoints.cli.main bench serve" 2>/dev/null || true
  pkill -f "vllm.entrypoints.openai.api_server" 2>/dev/null || true
  pkill -f "/usr/local/corex/bin/ixsys" 2>/dev/null || true
  sleep 3
  echo "--- 残留 ---"
  pgrep -af 'run_1219_|vllmBench_lite_final|api_server|bench serve|/usr/local/corex/bin/ixsys' | grep -v pgrep | head -6 || echo "无残留"
  # 还有残留就再等一轮强杀
  if pgrep -f 'vllmBench_lite_final|api_server|/usr/local/corex/bin/ixsys' | grep -v pgrep >/dev/null 2>&1; then
    sleep 5
    pkill -9 -f 'vllmBench_lite_final|vllm.entrypoints.openai.api_server|/usr/local/corex/bin/ixsys' 2>/dev/null || true
  fi
  sleep 2
  echo "--- 停止后 8848 ---"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"

  echo
  echo "===== 2. 准备 2case 配置 + 移走部分数据 ====="
  printf '128 2048\n2048 128\n' > "$CASES"
  echo "CASES_FILE=$CASES:"; cat "$CASES"
  # ixsys 正在跑的 128/2048 部分数据移走，避免 SKIP_EXISTING 误判
  P=$D/vllmBench-final/$IX/bs8_in128_out2048
  if [ -d "$P" ]; then
    mv "$P" "$P.partial_$TS" && echo "moved partial: $P -> $P.partial_$TS"
  fi
  # torch 的 128/2048 上次 OOM 无 trace，保留目录即可（verify_torch_trace 会判无效重跑）

  echo
  echo "===== 3. 后台启动 2case 采集（ixsys_base → torch_base） ====="
  cat > "$DRV" <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
CASES=$D/cases_2.txt
LOG=$D/final_base_run.log
echo "[2case] start $(date '+%F %T')" >> "$LOG"
docker exec "$CT" bash -lc "cd $D && CASES_FILE=$CASES SKIP_EXISTING=1 TEST_ID=1219-final-ixsys-base_20261217_183401 bash ./vllmBench_lite_final_ixsys_base.sh" >> "$LOG" 2>&1
echo "[2case] ixsys_base done rc=$? $(date '+%F %T')" >> "$LOG"
docker exec "$CT" bash -lc "cd $D && CASES_FILE=$CASES SKIP_EXISTING=1 TEST_ID=1219-final-torch-base_20261217_174757 PROFILE_ACTIVE_ITERATIONS=1000 bash ./vllmBench_lite_final_torch_base.sh" >> "$LOG" 2>&1
echo "[2case] torch_base done rc=$? $(date '+%F %T')" >> "$LOG"
echo "[2case] all done $(date '+%F %T')" >> "$LOG"
SCRIPT
  chmod +x "$DRV"
  setsid nohup bash "$DRV" >/dev/null 2>&1 < /dev/null &
  sleep 8
  echo "-- 进程 --"
  pgrep -af 'run_1219_2case|vllmBench_lite_final|api_server' | grep -v pgrep | head -4
  echo "-- 日志尾 --"
  tail -12 "$LOG"

  echo
  echo "===== 4. 状态 ====="
  tail -3 "$D/monitor_1219.log" 2>/dev/null
  du -sh "$D"/vllmBench-final/1219-final-* 2>/dev/null
  df -h /home | tail -1
  echo "进度: tail -f $LOG ；监控: tail -f $D/monitor_1219.log"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
