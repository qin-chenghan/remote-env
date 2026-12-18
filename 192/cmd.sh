#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 TP2 准备：停掉旧的 bf16 拷贝并清理；从 HF 下载 Qwen3-8B-W8A8(compressed-tensors, 9.4G)；部署 TP2 脚本。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
MODEL=/home/models/qwen3-8b-w8a8
OLD=/home/models/qwen3-8b
REPO="${HF_REPO:-ramblingpolymath/Qwen3-8B-W8A8}"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停旧拷贝+清 bf16；下载 Qwen3-8B-W8A8；部署 TP2 脚本"

  echo
  echo "===== 1. 现状 ====="
  ls /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null
  df -h /home | tail -1
  pgrep -af 'scp -r.*Qwen3-8B|copy_qwen3_8b' | grep -v pgrep | head -3 || echo "无拷贝进程"

  echo
  echo "===== 2. 停掉旧 bf16 拷贝并清理 ====="
  pkill -f 'scp -r.*141.61.11.184:/home/models/141.61.11.192.bak/Qwen3-8B' 2>/dev/null || true
  pkill -f 'copy_qwen3_8b' 2>/dev/null || true
  sleep 1
  if [ -d "$OLD" ]; then
    echo "rm -rf $OLD ($(du -sh "$OLD" 2>/dev/null | cut -f1))"
    rm -rf "$OLD"
  fi
  ls /home/models/ 2>/dev/null
  df -h /home | tail -1

  echo
  echo "===== 3. 部署 TP2 脚本 ====="
  cp -f "$DIR/tp2/vllmBench_lite_final_base_tp2.sh" "$D/vllmBench_lite_final_base_tp2.sh"
  cp -f "$DIR/tp2/vllmBench_lite_final_opt_tp2.sh" "$D/vllmBench_lite_final_opt_tp2.sh"
  chmod +x "$D"/vllmBench_lite_final_*_tp2.sh
  bash -n "$D/vllmBench_lite_final_base_tp2.sh" && echo "base syntax OK"
  bash -n "$D/vllmBench_lite_final_opt_tp2.sh" && echo "opt syntax OK"
  grep -n "MODEL_PATH=\|quantization\|GPU_LIST=\|GPUS_PER_INSTANCE=" "$D/vllmBench_lite_final_base_tp2.sh" | head -6

  echo
  echo "===== 4. 后台下载 $REPO ====="
  if [ -f "$MODEL/config.json" ] && [ -f "$MODEL/model.safetensors.index.json" ]; then
    echo "已存在: $(du -sh "$MODEL" | cut -f1)"
  else
    LOG=/tmp/dl_qwen3_8b_w8a8.log
    : > "$LOG"
    setsid nohup docker exec -e HF_HUB_ENABLE_HF_TRANSFER=1 corex5-py311 bash -lc '
      set -e
      source /home/qch/env/set_proxy.sh 2>/dev/null || true
      echo "[start] $(date "+%F %T") repo='"$REPO"'" >> /tmp/dl_qwen3_8b_w8a8.log
      env -u PYTHONPATH -u PYTHONHOME /opt/corex311/bin/python3 - <<PY >> /tmp/dl_qwen3_8b_w8a8.log 2>&1
from huggingface_hub import snapshot_download
p = snapshot_download("'"$REPO"'", local_dir="/home/models/qwen3-8b-w8a8")
print("downloaded to", p)
PY
      echo "[done] $(date "+%F %T")" >> /tmp/dl_qwen3_8b_w8a8.log
      du -sh /home/models/qwen3-8b-w8a8 >> /tmp/dl_qwen3_8b_w8a8.log 2>&1
    ' >/dev/null 2>&1 < /dev/null &
    sleep 8
    echo "下载进程: $(pgrep -af "snapshot_download|huggingface" | grep -v pgrep | head -3)"
    tail -5 "$LOG" 2>/dev/null
    echo "进度: tail -f $LOG ; du -sh $MODEL"
  fi

  echo
  echo "===== 5. GPU/端口 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
