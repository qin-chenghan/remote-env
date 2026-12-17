#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。重部署四份脚本（MODEL_PATH 硬设修复）+ dry-run；查搬迁进度。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
MVLOG=/tmp/mv_models_rest_192to184.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：重部署四份脚本(MODEL_PATH硬设)+dry-run；查模型搬迁进度"

  echo
  echo "===== 1. 重部署四份脚本 ====="
  for f in vllmBench_lite_final_torch_base.sh vllmBench_lite_final_torch_opt.sh \
           vllmBench_lite_final_ixsys_base.sh vllmBench_lite_final_ixsys_opt.sh; do
    if cmp -s "$DIR/$f" "$D/$f"; then echo "UNCHANGED: $f"; continue; fi
    cp -f "$DIR/$f" "$D/$f"; chmod +x "$D/$f"
    bash -n "$D/$f" && echo "deployed+syntax OK: $f" || echo "SYNTAX FAIL: $f"
  done
  grep -n "^MODEL_PATH" "$D"/vllmBench_lite_final_*.sh

  echo
  echo "===== 2. 四份脚本 dry-run ====="
  for spec in torch_base torch_opt ixsys_base ixsys_opt; do
    echo "---- $spec ----"
    docker exec "$CT" bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_${spec}.sh" 2>&1 | tail -6
  done

  echo
  echo "===== 3. 模型搬迁进度 ====="
  df -h /home | tail -1
  echo "--- 本地 models ---"
  ls /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null | sort -h
  echo "--- 进程 ---"
  pgrep -af 'mv_models_rest|scp .*models' | head -4 || echo "无搬迁进程"
  echo "--- 日志 ---"
  tail -8 "$MVLOG" 2>/dev/null
  echo "--- 184 已到 ---"
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 'du -sh /home/models/141.61.11.192.bak/* 2>/dev/null; df -h /home | tail -1' 2>/dev/null

  echo
  echo "===== 4. 运行环境 ====="
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
