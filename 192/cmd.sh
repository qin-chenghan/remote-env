#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 TP2(qwen3-8b, TP=2) 准备：部署脚本 + 同步新版 ranks toolkit + 从 32 拷 qwen3-8b + dry-run。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
SRC32="${SRC32:-root@141.61.11.32}"   # 32 与 192 同区内网直连（端口 22）
MODEL=/home/models/qwen3-8b

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：TP2 准备（脚本 + toolkit + 模型拷贝）"

  echo
  echo "===== 1. 现状 ====="
  ls /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null
  df -h /home | tail -1
  ls "$D"/lhctl.py "$D"/liblitehost.so 2>/dev/null
  echo "--- 192 toolkit 是否支持 --ranks ---"
  grep -n "ranks" "$D/lhctl.py" 2>/dev/null | head -3 || echo "旧版无 ranks"

  echo
  echo "===== 2. 部署 TP2 脚本 ====="
  mkdir -p "$D"
  cp -f "$DIR/tp2/vllmBench_lite_final_base_tp2.sh" "$D/vllmBench_lite_final_base_tp2.sh"
  cp -f "$DIR/tp2/vllmBench_lite_final_opt_tp2.sh" "$D/vllmBench_lite_final_opt_tp2.sh"
  chmod +x "$D"/vllmBench_lite_final_*_tp2.sh
  bash -n "$D/vllmBench_lite_final_base_tp2.sh" && echo "base syntax OK"
  bash -n "$D/vllmBench_lite_final_opt_tp2.sh" && echo "opt syntax OK"

  echo
  echo "===== 3. 同步新版 toolkit（保留本机 liblitehost.so/build.json） ====="
  for f in lhctl.py lh_common.py lh_runtime.py analyze_litehost.py bench_driver.py light_host_worker.py; do
    if [ -f "$DIR/tp2/$f" ]; then
      cp -f "$DIR/tp2/$f" "$D/$f"
      echo "copied $f"
    fi
  done
  grep -n "ranks" "$D/lhctl.py" | head -3

  echo
  echo "===== 4. 拷 qwen3-8b 模型（16G，从 32 直 scp） ====="
  if [ -d "$MODEL" ] && [ -f "$MODEL/model.safetensors.index.json" ]; then
    echo "已存在: $MODEL ($(du -sh "$MODEL" | cut -f1))"
  else
    echo "开始拷贝 (后台, 16G 内网约数分钟)..."
    LOG=/tmp/copy_qwen3_8b.log
    : > "$LOG"
    setsid nohup bash -c '
      set -e
      mkdir -p /home/models
      echo "[start] $(date "+%F %T")" >> /tmp/copy_qwen3_8b.log
      scp -r -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 '"$SRC32"':/home/model/qwen3-8b /home/models/ >> /tmp/copy_qwen3_8b.log 2>&1
      echo "[done] $(date "+%F %T")" >> /tmp/copy_qwen3_8b.log
      du -sh /home/models/qwen3-8b >> /tmp/copy_qwen3_8b.log 2>&1
    ' >/dev/null 2>&1 < /dev/null &
    sleep 3
    echo "拷贝进程: $(pgrep -af "scp -r.*qwen3-8b" | head -2)"
    tail -3 "$LOG" 2>/dev/null
    echo "进度: tail -f $LOG ; ls /home/models/qwen3-8b"
  fi

  echo
  echo "===== 5. dry-run（模型未就绪时也能跑：脚本只检查目录存在，先跳过） ====="
  if [ -d "$MODEL" ]; then
    docker exec corex5-py311 bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_base_tp2.sh" 2>&1 | grep -E "SERVER:|CASES:|ERROR" | cut -c1-260
  else
    echo "模型未就绪，暂不 dry-run"
  fi

  echo
  echo "===== 6. GPU/端口 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
