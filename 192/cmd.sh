#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。等待模型搬迁完成 → 空间够则后台顺序启动 base 采集(torch_base, ixsys_base)。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
MVLOG=/tmp/mv_models_rest_192to184.log
DRV=/tmp/run_1219_base.sh
DRVLOG=/home/qch/scripts/litehost_perf/final_base_run.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：等搬迁完 → 后台启动 base(torch_base, ixsys_base)"

  echo
  echo "===== 1. 等待模型搬迁（最多 15 分钟） ====="
  for i in $(seq 1 90); do
    if ! pgrep -f mv_models_rest >/dev/null 2>&1; then
      echo "搬迁进程已结束（等待 $((i*10))s）"
      break
    fi
    if (( i % 6 == 0 )); then
      echo "-- 第 $((i*10))s -- $(df -h /home | tail -1) | 184: $(ssh -o BatchMode=yes -o ConnectTimeout=5 root@141.61.11.184 'du -sh /home/models/141.61.11.192.bak/Qwen3.5-27B-GPTQ-Int4 2>/dev/null' 2>/dev/null)"
    fi
    sleep 10
  done
  if pgrep -f mv_models_rest >/dev/null 2>&1; then
    echo "!! 15 分钟后搬迁仍未结束，本轮不启动采集；稍后重跑本脚本"
  fi
  echo "--- 搬迁日志 ---"
  tail -10 "$MVLOG" 2>/dev/null
  echo "--- /home/models ---"
  ls /home/models/ 2>/dev/null; du -sh /home/models/* 2>/dev/null | sort -h
  df -h /home | tail -1

  echo
  echo "===== 2. 启动条件检查 ====="
  FREE_G=$(df --output=avail -BG /home 2>/dev/null | tail -1 | tr -dc '0-9')
  echo "FREE_G=${FREE_G:-unknown}"
  if pgrep -f mv_models_rest >/dev/null 2>&1; then
    echo "搬迁未结束，未启动"
  elif [ -n "$FREE_G" ] && [ "$FREE_G" -lt 45 ]; then
    echo "余量不足 45G（${FREE_G}G），未启动"
  elif pgrep -af 'vllmBench_lite_final|api_server' | grep -v pgrep >/dev/null 2>&1; then
    echo "已有采集/服务在跑，不重复启动"
    pgrep -af 'vllmBench_lite_final|api_server' | head -3
  else
    echo "8848: $(ss -ltnp 2>/dev/null | grep 8848 || echo 空闲)"
    cat > "$DRV" <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
LOG=/home/qch/scripts/litehost_perf/final_base_run.log
echo "[start] $(date '+%F %T')" >> "$LOG"
docker exec "$CT" bash -lc "cd $D && bash ./vllmBench_lite_final_torch_base.sh" >> "$LOG" 2>&1
echo "[torch_base done] rc=$? $(date '+%F %T')" >> "$LOG"
docker exec "$CT" bash -lc "cd $D && bash ./vllmBench_lite_final_ixsys_base.sh" >> "$LOG" 2>&1
echo "[ixsys_base done] rc=$? $(date '+%F %T')" >> "$LOG"
echo "[all done] $(date '+%F %T')" >> "$LOG"
SCRIPT
    chmod +x "$DRV"
    : > "$DRVLOG"
    setsid nohup bash "$DRV" >/dev/null 2>&1 < /dev/null &
    sleep 15
    echo "-- 已启动 --"
    pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | head -5
    tail -15 "$DRVLOG" 2>/dev/null
    echo "进度: docker exec $CT bash -lc 'tail -f $DRVLOG'"
    echo "结果: $D/vllmBench-final/1219-final-{torch,ixsys}-base_*/"
  fi

  echo
  echo "===== 3. 运行环境 ====="
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
