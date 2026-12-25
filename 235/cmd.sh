#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入**。235 用代理（宿主 /home/qch/env/set_proxy.sh）从 ModelScope 下载
#       Qwen3-8B-W8A8-INT8 到 /home/models/qwen3-8b-w8a8（与 zen4/920B 同一模型同路径）。
#       先在小文件上确认代理可用，再分块并行下载 model.safetensors。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

REPO="RedHatAI/Qwen3-8B-W8A8-INT8"
BASE="https://www.modelscope.cn/api/v1/models/$REPO/repo?Revision=master&FilePath="
DST=/home/models/qwen3-8b-w8a8
TOTAL=9438580672
CHUNK=536870912   # 512MB

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### arch:   $(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：235 代理下载 Qwen3-8B-W8A8-INT8（ModelScope）"
  echo

  echo "===== 0. 环境 ===== "
  df -BG /home | tail -1
  echo "-- 代理 --"
  ls -l /home/qch/env/set_proxy.sh 2>/dev/null && grep -E 'http_proxy|https_proxy|no_proxy' /home/qch/env/set_proxy.sh | head -5
  echo "-- 已有目录? --"
  ls -la "$DST" 2>/dev/null | head -20 || echo "无 $DST"

  echo
  echo "===== 1. 小文件下载（验证代理 + 模型元数据） ====="
  mkdir -p "$DST" "$DST/parts"
  if [ ! -f "$DST/config.json" ]; then
    for f in config.json generation_config.json tokenizer_config.json tokenizer.json chat_template.jinja configuration.json recipe.yaml; do
      source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
      http=$(curl -sL --retry 3 --retry-delay 3 -m 180 -o "$DST/$f" -w '%{http_code}' "${BASE}${f}" 2>/dev/null)
      echo "dl $f http=$http size=$(stat -c%s "$DST/$f" 2>/dev/null || echo 0)"
      if [ "$http" != "200" ]; then
        sleep 2
        http=$(curl -sL --retry 3 --retry-delay 3 -m 180 -o "$DST/$f" -w '%{http_code}' "${BASE}${f}" 2>/dev/null)
        echo "  retry $f http=$http size=$(stat -c%s "$DST/$f" 2>/dev/null || echo 0)"
      fi
    done
  else
    echo "小文件已存在，跳过"
  fi
  ls -la "$DST" 2>/dev/null | head -15
  echo "-- 小文件校验 --"
  grep -E '"(architectures|quantization_config|num_hidden_layers)"' "$DST/config.json" 2>/dev/null | head -5
  echo "-- 代理连通性（测 100 字节 range） --"
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  curl -sIL -m 60 -r 0-99 "${BASE}model.safetensors" 2>/dev/null | grep -Ei 'HTTP/|content-range|content-length' | head -5

  echo
  echo "===== 2. 分块下载 model.safetensors（后台，$CHUNK 字节/块，4 路并行） ====="
  # 若已有完整文件则跳过
  if [ -f "$DST/model.safetensors" ]; then
    sz=$(stat -c%s "$DST/model.safetensors" 2>/dev/null)
    echo "已有 model.safetensors size=$sz（目标 $TOTAL）"
    if [ "$sz" = "$TOTAL" ]; then
      echo "已完整，停止"
      echo "### 完成：model.safetensors 已存在"
      exit 0
    fi
  fi
  echo "parts 目录："; ls -la "$DST/parts" 2>/dev/null | head -5

  cat > /tmp/dl_8b_chunks.sh <<'EOS'
#!/usr/bin/env bash
set -u
BASE="https://www.modelscope.cn/api/v1/models/RedHatAI/Qwen3-8B-W8A8-INT8/repo?Revision=master&FilePath="
DST=/home/models/qwen3-8b-w8a8
TOTAL=9438580672
CHUNK=536870912
N=$(( (TOTAL + CHUNK - 1) / CHUNK ))
source /home/qch/env/set_proxy.sh
log(){ printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
mkdir -p "$DST/parts"
fetch_one() {
  local i="$1"
  local s=$(( i * CHUNK )); local e=$(( s + CHUNK - 1 ))
  [ $e -ge $TOTAL ] && e=$((TOTAL-1))
  local need=$(( e - s + 1 ))
  local p; p=$(printf '%s/parts/part_%02d' "$DST" "$i")
  local have; have=$(stat -c%s "$p.done" 2>/dev/null || echo 0)
  [ "$have" = "$need" ] && return 0
  rm -f "$p.tmp"
  curl -fsL --retry 5 --retry-delay 5 -m 1800 -r "$s-$e" -o "$p.tmp" "${BASE}model.safetensors" >> "$DST/dl.log" 2>&1
  if [ "$(stat -c%s "$p.tmp" 2>/dev/null || echo 0)" = "$need" ]; then
    mv -f "$p.tmp" "$p.done"; log "part $i done"
  else
    log "part $i incomplete $(stat -c%s "$p.tmp" 2>/dev/null || echo 0)/$need"
  fi
}
for round in $(seq 1 30); do
  pending=()
  for i in $(seq 0 $((N-1))); do
    s=$(( i * CHUNK )); e=$(( s + CHUNK - 1 )); [ $e -ge $TOTAL ] && e=$((TOTAL-1))
    need=$(( e - s + 1 )); p=$(printf '%s/parts/part_%02d' "$DST" "$i")
    have=$(stat -c%s "$p.done" 2>/dev/null || echo 0)
    [ "$have" = "$need" ] || pending+=("$i")
  done
  log "round $round pending=${#pending[@]}/$N"
  [ ${#pending[@]} -eq 0 ] && break
  # 每批 4 路并行
  for (( k=0; k<${#pending[@]}; k+=4 )); do
    for (( j=k; j<k+4 && j<${#pending[@]}; j++ )); do
      fetch_one "${pending[$j]}" &
    done
    wait
  done
done
all_ok=1
for i in $(seq 0 $((N-1))); do
  p=$(printf '%s/parts/part_%02d' "$DST" "$i")
  [ -f "$p.done" ] || { all_ok=0; log "missing $p.done"; break; }
done
if [ "$all_ok" = 1 ]; then
  log "拼接 model.safetensors"
  : > "$DST/model.safetensors.tmp"
  for i in $(seq 0 $((N-1))); do cat "$(printf '%s/parts/part_%02d' "$DST" "$i").done" >> "$DST/model.safetensors.tmp"; done
  sz=$(stat -c%s "$DST/model.safetensors.tmp")
  if [ "$sz" = "$TOTAL" ]; then mv -f "$DST/model.safetensors.tmp" "$DST/model.safetensors"; log "DONE size=$sz"; rm -rf "$DST/parts"; else log "SIZE MISMATCH $sz != $TOTAL"; fi
else
  log "FAIL：缺块"
fi
EOS
  chmod +x /tmp/dl_8b_chunks.sh
  nohup bash /tmp/dl_8b_chunks.sh > "$DST/dl_chunks.log" 2>&1 &
  echo "started pid=$!"
  sleep 5
  echo "-- dl_chunks.log --"; tail -5 "$DST/dl_chunks.log" 2>/dev/null
  echo "-- dl.log --"; tail -3 "$DST/dl.log" 2>/dev/null
  echo
  echo "### 完成：235 8B 下载已启动（后台）"
  echo "进度查看（下次 pull 前可手动）：tail -f $DST/dl_chunks.log; du -sh $DST/parts"
} 2>&1 | tee "$OUT"
