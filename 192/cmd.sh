#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 用 hf-mirror.com 下载 Qwen3-8B-W8A8（compressed-tensors, 9.4G）到 /home/models/qwen3-8b-w8a8。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
REPO="${HF_REPO:-ramblingpolymath/Qwen3-8B-W8A8}"
MIRROR="${HF_ENDPOINT:-https://hf-mirror.com}"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：用 hf-mirror 下载 $REPO"

  echo
  echo "===== 1. 镜像连通性（容器内） ====="
  docker exec corex5-py311 bash -lc "
    echo '-- direct hf-mirror (no proxy) --'
    env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -s -m 10 -o /dev/null -w '%{http_code}\n' $MIRROR 2>&1
    echo '-- hf-mirror via proxy --'
    source /home/qch/env/set_proxy.sh 2>/dev/null
    curl -s -m 10 -o /dev/null -w '%{http_code}\n' $MIRROR 2>&1
    echo '-- hf-mirror API (no proxy) --'
    env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -s -m 10 -o /dev/null -w '%{http_code}\n' $MIRROR/api/models/$REPO 2>&1
  " 2>&1

  echo
  echo "===== 2. 后台下载 ====="
  if [ -f "$MODEL/config.json" ] && [ -f "$MODEL/model.safetensors.index.json" ]; then
    echo "已存在: $(du -sh "$MODEL" | cut -f1)"
  else
    mkdir -p "$MODEL"
    LOG=/home/qch/dl_qwen3_8b_w8a8.log
    : > "$LOG"
    setsid nohup docker exec -e HF_HUB_ENABLE_HF_TRANSFER=1 -e HF_ENDPOINT="$MIRROR" corex5-py311 bash -lc '
      set -e
      unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
      echo "[start] $(date "+%F %T") mirror='"$MIRROR"' repo='"$REPO"'" >> /home/qch/dl_qwen3_8b_w8a8.log
      env -u PYTHONPATH -u PYTHONHOME -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
        /opt/corex311/bin/python3 - <<PY >> /home/qch/dl_qwen3_8b_w8a8.log 2>&1
from huggingface_hub import snapshot_download
p = snapshot_download("'"$REPO"'", local_dir="/home/models/qwen3-8b-w8a8")
print("downloaded to", p)
PY
      echo "[done] $(date "+%F %T")" >> /home/qch/dl_qwen3_8b_w8a8.log
      du -sh /home/models/qwen3-8b-w8a8 >> /home/qch/dl_qwen3_8b_w8a8.log 2>&1
    ' >/dev/null 2>&1 < /dev/null &
    sleep 10
    echo "-- 进程 --"
    pgrep -af 'snapshot_download|huggingface|python3 -' | grep -v pgrep | head -3 || echo "无进程"
    echo "-- 日志尾 --"
    tail -8 "$LOG" 2>/dev/null
    echo "进度: tail -f $LOG ; du -sh $MODEL"
  fi

  echo
  echo "===== 3. 磁盘/GPU ====="
  df -h /home | tail -1
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
