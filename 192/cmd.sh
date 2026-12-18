#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。192 宿主经代理从 hf-mirror.com 用 curl 下载 Qwen3-8B-W8A8 到 /home/models/qwen3-8b-w8a8。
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
  echo "### 写入：宿主经代理 curl 从 hf-mirror 下载 $REPO"

  echo
  echo "===== 1. 清旧目录 + 探测 ====="
  rm -rf "$MODEL"
  mkdir -p "$MODEL"
  source /home/qch/env/set_proxy.sh 2>/dev/null
  echo "proxy=$http_proxy"
  echo "-- API --"
  curl -s -m 30 "$MIRROR/api/models/$REPO" -o /tmp/repo_api.json -w "http=%{http_code} size=%{size_download}\n"
  head -c 300 /tmp/repo_api.json; echo
  echo "-- 测 config.json --"
  curl -s -m 30 -L "$MIRROR/$REPO/resolve/main/config.json" -o /tmp/test_config.json -w "http=%{http_code} size=%{size_download}\n"
  head -c 200 /tmp/test_config.json; echo

  echo
  echo "===== 2. 后台下载全部文件 ====="
  LOG=/home/qch/dl_qwen3_8b_w8a8.log
  : > "$LOG"
  cat > /tmp/dl_w8a8.sh <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
source /home/qch/env/set_proxy.sh 2>/dev/null
MODEL=/home/models/qwen3-8b-w8a8
REPO=ramblingpolymath/Qwen3-8B-W8A8
MIRROR=https://hf-mirror.com
LOG=/home/qch/dl_qwen3_8b_w8a8.log
echo "[start] $(date '+%F %T')" >> "$LOG"
# 用 API 拿文件列表
curl -s -m 60 "$MIRROR/api/models/$REPO" -o /tmp/repo_api.json
FILES=$(python3 - <<'PY'
import json
d=json.load(open('/tmp/repo_api.json'))
for s in d.get('siblings',[]):
    n=s['rfilename']
    if n.endswith('/'): continue
    print(n)
PY
)
echo "$FILES" | wc -l >> "$LOG"
for f in $FILES; do
  out="$MODEL/$f"
  mkdir -p "$(dirname "$out")"
  if [ -s "$out" ] && [ "$(basename "$f")" != "config.json" ]; then continue; fi
  echo "[dl] $f $(date '+%F %T')" >> "$LOG"
  curl -fL --retry 3 --retry-delay 5 -m 3600 -C - -o "$out" "$MIRROR/$REPO/resolve/main/$f" >> "$LOG" 2>&1
  rc=$?
  echo "  rc=$rc size=$(stat -c %s "$out" 2>/dev/null)" >> "$LOG"
  [ $rc -ne 0 ] && echo "[ERR] $f rc=$rc" >> "$LOG"
done
echo "[done] $(date '+%F %T')" >> "$LOG"
du -sh "$MODEL" >> "$LOG" 2>&1
ls -la "$MODEL" >> "$LOG" 2>&1
SCRIPT
  chmod +x /tmp/dl_w8a8.sh
  setsid nohup bash /tmp/dl_w8a8.sh >/dev/null 2>&1 < /dev/null &
  sleep 10
  echo "-- 进程 --"
  pgrep -af 'dl_w8a8' | grep -v pgrep | head -3 || echo "无进程"
  echo "-- 日志尾 --"
  tail -10 "$LOG" 2>/dev/null
  echo "-- 目录 --"
  ls -la "$MODEL" 2>/dev/null | head -15
  echo "进度: tail -f $LOG ; du -sh $MODEL"
  df -h /home | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
