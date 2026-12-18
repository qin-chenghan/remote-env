#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**。停掉 curl 整文件下载；改分段（512MB/段，4 路并行，每段独立重试）下载 model.safetensors。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
MODEL=/home/models/qwen3-8b-w8a8
TOT=9438580672
PARTS=$MODEL/parts
{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：停整文件 curl → 分段并行下载"

  echo
  echo "===== 1. 停旧下载 ====="
  pkill -f dl_ms.sh 2>/dev/null || true
  sleep 1
  pkill -f 'curl.*model.safetensors' 2>/dev/null || true
  sleep 1
  pgrep -af 'dl_ms|curl.*model.safetensors' | grep -v pgrep | head -3 || echo "已停"
  rm -f "$MODEL/model.safetensors"
  echo "removed partial model.safetensors"

  echo
  echo "===== 2. 分段下载脚本 ====="
  mkdir -p "$PARTS"
  LOG=/home/qch/dl_chunks.log
  : > "$LOG"
  cat > /tmp/dl_chunks.sh <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
source /home/qch/env/set_proxy.sh 2>/dev/null
MODEL=/home/models/qwen3-8b-w8a8
PARTS=$MODEL/parts
TOT=9438580672
CHUNK=$((512*1024*1024))
URL="https://www.modelscope.cn/api/v1/models/RedHatAI/Qwen3-8B-W8A8-INT8/repo?Revision=master&FilePath=model.safetensors"
LOG=/home/qch/dl_chunks.log
echo "[start] $(date '+%F %T')" >> "$LOG"
n=$(( (TOT + CHUNK - 1) / CHUNK ))
dl_one() {
  local i=$1
  local s=$(( i * CHUNK ))
  local e=$(( s + CHUNK - 1 ))
  [ $e -ge $TOT ] && e=$((TOT - 1))
  local want=$(( e - s + 1 ))
  local out="$PARTS/part_$(printf '%02d' $i)"
  local cur=$(stat -c %s "$out" 2>/dev/null || echo 0)
  [ "$cur" = "$want" ] && { echo "[ok] $i exists" >> "$LOG"; return 0; }
  local s2=$(( s + cur ))
  for try in 1 2 3 4 5 6; do
    curl -fsL --retry 3 --retry-delay 3 -m 1800 -r "$s2-$e" -o "$out.tmp" "$URL" >> "$LOG" 2>&1
    local rc=$?
    local got=$(stat -c %s "$out.tmp" 2>/dev/null || echo 0)
    if [ $rc -eq 0 ] && [ "$got" = "$(( e - s2 + 1 ))" ]; then
      # 追加到已有部分
      if [ "$cur" -gt 0 ]; then cat "$out.tmp" >> "$out"; else mv "$out.tmp" "$out"; fi
      rm -f "$out.tmp"
      echo "[done] part $i size=$(stat -c %s "$out") $(date '+%F %T')" >> "$LOG"
      return 0
    fi
    echo "[retry] part $i try=$try rc=$rc got=$got want=$((e-s2+1)) $(date '+%F %T')" >> "$LOG"
    rm -f "$out.tmp"
    sleep 5
  done
  echo "[FAIL] part $i" >> "$LOG"
  return 1
}
export -f dl_one
export PARTS URL CHUNK TOT LOG
seq 0 $((n-1)) | xargs -P 4 -I{} bash -c 'dl_one {}'
# 拼接
echo "[merge] $(date '+%F %T')" >> "$LOG"
: > "$MODEL/model.safetensors"
for i in $(seq 0 $((n-1))); do
  f="$PARTS/part_$(printf '%02d' $i)"
  [ -f "$f" ] || { echo "[ERR] missing $f" >> "$LOG"; exit 1; }
  cat "$f" >> "$MODEL/model.safetensors"
done
sz=$(stat -c %s "$MODEL/model.safetensors")
echo "[merged] size=$sz want=$TOT $(date '+%F %T')" >> "$LOG"
if [ "$sz" = "$TOT" ]; then
  echo "[DONE] OK" >> "$LOG"
  rm -rf "$PARTS"
else
  echo "[DONE] SIZE MISMATCH" >> "$LOG"
fi
SCRIPT
  chmod +x /tmp/dl_chunks.sh
  setsid nohup bash /tmp/dl_chunks.sh >/dev/null 2>&1 < /dev/null &
  sleep 15
  echo "-- 进程 --"
  pgrep -af 'dl_chunks|curl.*modelscope' | grep -v pgrep | head -6
  echo "-- 日志 --"
  tail -8 "$LOG" 2>/dev/null
  echo "-- parts --"
  ls -la "$PARTS" 2>/dev/null | head -10
  echo "进度: tail -f $LOG ; du -sh $PARTS"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
