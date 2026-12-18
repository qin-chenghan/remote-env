#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。在 184 下载 Qwen3-8B-W8A8 (RedHatAI, ModelScope)，后台 + 每 60s 记录进度；下完自动 scp 到 192。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
REPO="RedHatAI/Qwen3-8B-W8A8-INT8"
BASE="https://www.modelscope.cn/api/v1/models/$REPO/repo?Revision=master&FilePath="
LOG=/home/qch/dl_qwen3_8b_w8a8.log
WLOG=/home/qch/dl_qwen3_8b_w8a8.watch.log

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：184 下载 Qwen3-8B-W8A8 + watch 进度 + 完成后 scp 到 192"

  echo
  echo "===== 1. 现状 ====="
  ls -d "$MODEL" 2>/dev/null || echo "无模型目录"
  df -h /home | tail -1
  ls -la /home/qch/env/set_proxy.sh 2>/dev/null || echo "无 set_proxy.sh"
  ls -la ~/.ssh/id_* 2>/dev/null | head -4
  echo "--- 到 192 的免密 ---"
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.192 'hostname; echo 192-ok' 2>&1 | tail -2

  echo
  echo "===== 2. 启动下载（后台） ====="
  mkdir -p "$MODEL"
  : > "$LOG"; : > "$WLOG"
  cat > /tmp/dl_ms_184.sh <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
source /home/qch/env/set_proxy.sh 2>/dev/null
MODEL=/home/models/qwen3-8b-w8a8
REPO="RedHatAI/Qwen3-8B-W8A8-INT8"
BASE="https://www.modelscope.cn/api/v1/models/$REPO/repo?Revision=master&FilePath="
LOG=/home/qch/dl_qwen3_8b_w8a8.log
echo "[start] $(date '+%F %T') modelscope $REPO proxy=$http_proxy" >> "$LOG"
FILES=".gitattributes README.md chat_template.jinja config.json configuration.json generation_config.json recipe.yaml tokenizer.json tokenizer_config.json model.safetensors"
for f in $FILES; do
  out="$MODEL/$f"
  echo "[dl] $f $(date '+%F %T')" >> "$LOG"
  curl -fL --retry 5 --retry-delay 5 --retry-all-errors -m 7200 -C - -o "$out" "$BASE$f" >> "$LOG" 2>&1
  rc=$?
  echo "  rc=$rc size=$(stat -c %s "$out" 2>/dev/null)" >> "$LOG"
done
echo "[done] $(date '+%F %T')" >> "$LOG"
du -sh "$MODEL" >> "$LOG" 2>&1
SCRIPT
  chmod +x /tmp/dl_ms_184.sh
  setsid nohup bash /tmp/dl_ms_184.sh >/dev/null 2>&1 < /dev/null &
  sleep 8
  echo "下载进程: $(pgrep -af dl_ms_184 | grep -v pgrep | head -2)"
  tail -2 "$LOG" 2>/dev/null | tr '\r' '\n' | tail -2

  echo
  echo "===== 3. 启动 watch 监控（每 60s 记录，下完自动 scp 到 192） ====="
  cat > /tmp/watch_dl_184.sh <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
MODEL=/home/models/qwen3-8b-w8a8
WLOG=/home/qch/dl_qwen3_8b_w8a8.watch.log
DEST=root@141.61.11.192:/home/models/
while true; do
  if [ -f "$MODEL/model.safetensors" ]; then
    sz=$(stat -c %s "$MODEL/model.safetensors" 2>/dev/null || echo 0)
    tot=9438580672
    echo "$(date '+%F %T') size=$sz/$tot ($(( sz*100/tot ))%) procs=$(pgrep -fc dl_ms_184 || true)" >> "$WLOG"
    if [ "$sz" -ge "$tot" ] && ! pgrep -f dl_ms_184 >/dev/null 2>&1; then
      echo "$(date '+%F %T') DOWNLOAD COMPLETE -> scp to 192" >> "$WLOG"
      scp -r -o BatchMode=yes -o ConnectTimeout=10 "$MODEL" root@141.61.11.192:/home/models/ >> "$WLOG" 2>&1
      echo "$(date '+%F %T') scp rc=$?" >> "$WLOG"
      # 校验大小
      rsz=$(ssh -o BatchMode=yes root@141.61.11.192 "stat -c %s /home/models/qwen3-8b-w8a8/model.safetensors 2>/dev/null" 2>/dev/null || echo 0)
      echo "$(date '+%F %T') 192 size=$rsz" >> "$WLOG"
      if [ "$rsz" = "$tot" ]; then echo "$(date '+%F %T') ALL DONE" >> "$WLOG"; break; fi
      echo "$(date '+%F %T') 192 size mismatch, retry scp" >> "$WLOG"
      sleep 30
    fi
  else
    echo "$(date '+%F %T') no model.safetensors yet" >> "$WLOG"
  fi
  sleep 60
done
SCRIPT
  chmod +x /tmp/watch_dl_184.sh
  setsid nohup bash /tmp/watch_dl_184.sh >/dev/null 2>&1 < /dev/null &
  sleep 2
  echo "watch 进程: $(pgrep -af watch_dl_184 | grep -v pgrep | head -2)"
  echo "进度查看: tail -f $WLOG ; tail -f $LOG"
  echo "停止: pkill -f watch_dl_184.sh"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
