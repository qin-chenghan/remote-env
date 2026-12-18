#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 侧 watch：通过 ssh 查 184 的模型下载进度，下完自动 scp 到 192（192→184 免密已有）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
TOT=9438580672
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：192 从 184 拉模型（watch 184 下载完成）"

  echo
  echo "===== 1. 现状 ====="
  du -sh "$MODEL" 2>/dev/null
  echo "--- 184 模型下载进度 ---"
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 'stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null; pgrep -af dl_ms_184 | grep -v pgrep | head -2' 2>&1 | tail -4
  echo "--- 192 现有下载进程 ---"
  pgrep -af 'dl_ms' | grep -v pgrep | head -2 || echo "无"

  echo
  echo "===== 2. 启动 192 侧拉取 watch（后台，每 60s 查一次） ====="
  cat > /tmp/pull_from_184.sh <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
MODEL=/home/models/qwen3-8b-w8a8
TOT=9438580672
WLOG=/home/qch/pull_from_184.log
echo "[start] $(date '+%F %T')" >> "$WLOG"
while true; do
  sz=$(ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 'stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null || echo 0' 2>/dev/null)
  sz=${sz:-0}
  busy=$(ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 'pgrep -fc dl_ms_184 2>/dev/null || echo 0' 2>/dev/null)
  busy=${busy:-0}
  echo "$(date '+%F %T') 184 size=$sz/$TOT ($(( sz*100/TOT ))%) busy=$busy" >> "$WLOG"
  if [ "$sz" -ge "$TOT" ] && [ "$busy" = "0" ]; then
    echo "$(date '+%F %T') 184 COMPLETE -> pull to 192" >> "$WLOG"
    # 停 192 自己的下载
    pkill -f dl_ms.sh 2>/dev/null || true
    pkill -f 'curl.*modelscope' 2>/dev/null || true
    sleep 2
    mkdir -p /home/models
    scp -r -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new \
      root@141.61.11.184:/home/models/qwen3-8b-w8a8 /home/models/ >> "$WLOG" 2>&1
    echo "$(date '+%F %T') scp rc=$? size=$(stat -c %s "$MODEL/model.safetensors" 2>/dev/null)" >> "$WLOG"
    if [ "$(stat -c %s "$MODEL/model.safetensors" 2>/dev/null || echo 0)" = "$TOT" ]; then
      echo "$(date '+%F %T') ALL DONE" >> "$WLOG"; break
    fi
    sleep 30
  fi
  sleep 60
done
SCRIPT
  chmod +x /tmp/pull_from_184.sh
  if pgrep -f pull_from_184.sh >/dev/null 2>&1; then
    echo "watch 已在运行"
  else
    : > /home/qch/pull_from_184.log
    setsid nohup bash /tmp/pull_from_184.sh >/dev/null 2>&1 < /dev/null &
    sleep 2
    echo "watch 进程: $(pgrep -af pull_from_184 | grep -v pgrep | head -2)"
  fi
  echo "进度: tail -f /home/qch/pull_from_184.log"
  echo "停止: pkill -f pull_from_184.sh"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
