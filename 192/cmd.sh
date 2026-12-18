#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。停掉 hf-mirror 下载并删除已下文件；改从 ModelScope 下载 RedHatAI/Qwen3-8B-W8A8-INT8。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
REPO="RedHatAI/Qwen3-8B-W8A8-INT8"
BASE="https://www.modelscope.cn/api/v1/models/$REPO/repo?Revision=master&FilePath="

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停 hf-mirror 下载，改 ModelScope RedHatAI/Qwen3-8B-W8A8-INT8"

  echo
  echo "===== 1. 停旧下载 + 清理 ====="
  pkill -f dl_w8a8.sh 2>/dev/null || true
  pkill -f 'curl.*hf-mirror' 2>/dev/null || true
  sleep 1
  pgrep -af 'dl_w8a8|hf-mirror' | grep -v pgrep | head -3 || echo "无残留"
  rm -rf "$MODEL"
  echo "removed $MODEL"
  df -h /home | tail -1

  echo
  echo "===== 2. 后台从 ModelScope 下载 ====="
  mkdir -p "$MODEL"
  LOG=/home/qch/dl_qwen3_8b_w8a8.log
  : > "$LOG"
  cat > /tmp/dl_ms.sh <<SCRIPT
#!/usr/bin/env bash
set -uo pipefail
source /home/qch/env/set_proxy.sh 2>/dev/null
MODEL=$MODEL
BASE="$BASE"
LOG=$LOG
FILES=".gitattributes README.md chat_template.jinja config.json configuration.json generation_config.json recipe.yaml tokenizer.json tokenizer_config.json model.safetensors"
echo "[start] \$(date '+%F %T') modelscope $REPO" >> "\$LOG"
for f in \$FILES; do
  out="\$MODEL/\$f"
  echo "[dl] \$f \$(date '+%F %T')" >> "\$LOG"
  curl -fL --retry 3 --retry-delay 5 -m 3600 -C - -o "\$out" "\$BASE\$f" >> "\$LOG" 2>&1
  rc=\$?
  echo "  rc=\$rc size=\$(stat -c %s "\$out" 2>/dev/null)" >> "\$LOG"
done
echo "[done] \$(date '+%F %T')" >> "\$LOG"
du -sh "\$MODEL" >> "\$LOG" 2>&1
ls -la "\$MODEL" >> "\$LOG" 2>&1
SCRIPT
  chmod +x /tmp/dl_ms.sh
  setsid nohup bash /tmp/dl_ms.sh >/dev/null 2>&1 < /dev/null &
  sleep 12
  echo "-- 进程 --"
  pgrep -af 'dl_ms|curl.*modelscope' | grep -v pgrep | head -3 || echo "无进程"
  echo "-- 日志尾 --"
  tail -5 "$LOG" 2>/dev/null | tr '\r' '\n' | tail -3
  echo "-- 目录 --"
  ls -la "$MODEL" 2>/dev/null
  du -sh "$MODEL" 2>/dev/null
  echo "进度: tail -f $LOG ; du -sh $MODEL"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
