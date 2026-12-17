#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。部署 base 两份脚本(torch/ixsys) + dry-run；查模型搬迁；空间够则后台顺序启动 base 采集。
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
  echo "### 写入：部署 base 脚本(2 份)+dry-run+查搬迁+（空间够）后台启动 base 采集"

  echo
  echo "===== 1. 部署 base 两份脚本 ====="
  for f in vllmBench_lite_final_torch_base.sh vllmBench_lite_final_ixsys_base.sh; do
    if cmp -s "$DIR/$f" "$D/$f"; then echo "UNCHANGED: $f"; continue; fi
    cp -f "$DIR/$f" "$D/$f"; chmod +x "$D/$f"
    bash -n "$D/$f" && echo "deployed+syntax OK: $f" || echo "SYNTAX FAIL: $f"
  done
  grep -n "^MODEL_PATH" "$D"/vllmBench_lite_final_*_base.sh

  echo
  echo "===== 2. base 两份 dry-run ====="
  for spec in torch_base ixsys_base; do
    echo "---- $spec ----"
    docker exec "$CT" bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_${spec}.sh" 2>&1 | tail -6
  done

  echo
  echo "===== 3. 模型搬迁进度 ====="
  df -h /home | tail -1
  ls /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null | sort -h
  echo "--- 进程 ---"
  pgrep -af 'mv_models_rest|scp .*models' | head -4 || echo "无搬迁进程"
  echo "--- 日志 ---"
  tail -8 "$MVLOG" 2>/dev/null
  echo "--- 184 已到 ---"
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 'du -sh /home/models/141.61.11.192.bak/* 2>/dev/null; df -h /home | tail -1' 2>/dev/null

  echo
  echo "===== 4. 若搬迁完成且空间足够：后台启动 base 采集 ====="
  FREE_G=$(df --output=avail -BG /home 2>/dev/null | tail -1 | tr -dc '0-9')
  echo "FREE_G=${FREE_G:-unknown}"
  if pgrep -f mv_models_rest >/dev/null 2>&1; then
    echo "搬迁还在进行，先不启动采集；稍后再执行本脚本"
  elif [ -n "$FREE_G" ] && [ "$FREE_G" -lt 45 ]; then
    echo "余量不足 45G（${FREE_G}G），先不启动采集"
  elif pgrep -af 'vllmBench_lite_final|api_server' | grep -v pgrep >/dev/null 2>&1; then
    echo "已有采集/服务进程在跑，不重复启动"
    pgrep -af 'vllmBench_lite_final|api_server' | head -3
  else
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
    sleep 8
    echo "-- 已启动 --"
    pgrep -af 'run_1219_base|vllmBench_lite_final|api_server' | head -5
    tail -12 "$DRVLOG" 2>/dev/null
    echo "进度: docker exec $CT bash -lc 'tail -f $DRVLOG'"
  fi

  echo
  echo "===== 5. 运行环境 ====="
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
