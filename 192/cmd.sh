#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 从 184 的备份目录把 Qwen3-8B(bf16, 16G) scp 回 /home/models/qwen3-8b。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
MODEL=/home/models/qwen3-8b
SRC184=root@141.61.11.184
REMOTE_DIR=/home/models/141.61.11.192.bak

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：从 184 备份目录拷 Qwen3-8B 回 192"

  echo
  echo "===== 1. 现状 ====="
  ls /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null
  df -h /home | tail -1

  echo
  echo "===== 2. 184 备份目录 ====="
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$SRC184" "ls -la $REMOTE_DIR/ 2>/dev/null; du -sh $REMOTE_DIR/* 2>/dev/null" 2>&1 | head -20

  echo
  echo "===== 3. 拷贝（后台） ====="
  if [ -d "$MODEL" ] && [ -f "$MODEL/model.safetensors.index.json" ]; then
    echo "已存在 $MODEL ($(du -sh "$MODEL" | cut -f1))"
  else
    LOG=/tmp/copy_qwen3_8b.log
    : > "$LOG"
    setsid nohup bash -c '
      set -e
      echo "[start] $(date "+%F %T")" >> /tmp/copy_qwen3_8b.log
      if ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 "test -d /home/models/141.61.11.192.bak/Qwen3-8B"; then
        scp -r -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 \
          root@141.61.11.184:/home/models/141.61.11.192.bak/Qwen3-8B /home/models/qwen3-8b >> /tmp/copy_qwen3_8b.log 2>&1
      else
        echo "184 上没有 Qwen3-8B 备份" >> /tmp/copy_qwen3_8b.log
      fi
      echo "[done] $(date "+%F %T")" >> /tmp/copy_qwen3_8b.log
      du -sh /home/models/qwen3-8b >> /tmp/copy_qwen3_8b.log 2>&1
    ' >/dev/null 2>&1 < /dev/null &
    sleep 3
    echo "拷贝进程: $(pgrep -af "scp -r.*Qwen3-8B" | head -2)"
    tail -3 "$LOG" 2>/dev/null
    echo "进度: tail -f $LOG ; ls /home/models/qwen3-8b"
  fi

  echo
  echo "===== 4. GPU/端口 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
