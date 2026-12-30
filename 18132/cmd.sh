#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。18132 下载三模型到 /home/qch/models（后台跑，脚本立即返回）：
#   Qwen3-0.6B + bert-base-uncased（ModelScope，逐文件 sha256）
#   din_mmoe（GitCode LFS 37 片 → 拼接 → 解压）
#   代理做 TLS MITM：先取代理证书链当 CA（SSL_CERT_FILE），再跑 ddr5 验证过的两个脚本。
#   再跑一次本脚本会显示进度；下完会打印结果。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

MODELS_ROOT=/home/qch/models
DIN_DEST=$MODELS_ROOT/din_mmoe
DL_LOG=/home/qch/models/download.log
DL_PID=/home/qch/models/download.pid
DL_DONE=/home/qch/models/download.done

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：下载三模型到 $MODELS_ROOT（后台）"
  echo

  echo "===== 1. 状态 ====="
  mkdir -p "$MODELS_ROOT"
  if [[ -f "$DL_PID" ]] && kill -0 "$(cat "$DL_PID")" 2>/dev/null; then
    echo "DOWNLOAD RUNNING pid=$(cat "$DL_PID")"
    echo "-- 当前大小 --"
    du -sh "$MODELS_ROOT"/Qwen3-0.6B "$MODELS_ROOT"/bert-base-uncased "$MODELS_ROOT"/din_mmoe 2>/dev/null
    echo "-- 进度日志尾部 --"
    tail -15 "$DL_LOG" 2>/dev/null
    echo
    echo "### 下载进行中，稍后再跑本脚本查看"
    exit 0
  fi
  if [[ -f "$DL_DONE" ]]; then
    echo "DONE: $(cat "$DL_DONE" 2>/dev/null | head -3)"
    echo "-- 结果 --"
    du -sh "$MODELS_ROOT"/Qwen3-0.6B "$MODELS_ROOT"/bert-base-uncased "$MODELS_ROOT"/din_mmoe 2>/dev/null
    ls "$MODELS_ROOT"/din_mmoe/saved_model/1 2>/dev/null
    echo
    echo "### 下载已结束（见上）；如需重跑可 rm $DL_DONE 再跑"
    exit 0
  fi

  echo "===== 2. 启动后台下载 ====="
  # 用独立脚本以 nohup 运行；本脚本不阻塞
  cat > /home/qch/models/_dl_18132.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
DIR="${REMOTE_ENV_18132_DIR:-/home/qch/tools/remote-env/18132}"
MODELS_ROOT=/home/qch/models
DIN_DEST="$MODELS_ROOT/din_mmoe"
source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
hostport="${https_proxy#http://}"; hostport="${hostport#https://}"; hostport="${hostport%%/*}"
rm -f /tmp/proxy_chain.pem
openssl s_client -proxy "$hostport" -connect modelscope.cn:443 -servername modelscope.cn \
  -showcerts </dev/null 2>/dev/null | \
  awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{p=0}' > /tmp/proxy_chain.pem || true
echo "proxy_chain certs: $(grep -c 'BEGIN CERTIFICATE' /tmp/proxy_chain.pem 2>/dev/null || echo 0)"
if [[ -s /tmp/proxy_chain.pem ]]; then
  export SSL_CERT_FILE=/tmp/proxy_chain.pem REQUESTS_CA_BUNDLE=/tmp/proxy_chain.pem CURL_CA_BUNDLE=/tmp/proxy_chain.pem
fi
mkdir -p "$MODELS_ROOT" "$DIN_DEST"
echo "== $(date -u +%FT%TZ) start ModelScope (Qwen3-0.6B + bert-base-uncased)"
MODELS_ROOT="$MODELS_ROOT" python3 "$DIR/fetch_modelscope.py" && echo "== modelscope OK"
echo "== $(date -u +%FT%TZ) start din_mmoe (GitCode LFS)"
DEST="$DIN_DEST" python3 "$DIR/din_lfs_fetch.py" && echo "== din_mmoe OK"
date -u +%FT%TZ > /home/qch/models/download.done
echo "== ALL DONE $(date -u +%FT%TZ)"
EOS
  chmod +x /home/qch/models/_dl_18132.sh
  rm -f "$DL_DONE" "$DL_PID"
  : > "$DL_LOG"
  REMOTE_ENV_18132_DIR="$DIR" nohup /home/qch/models/_dl_18132.sh > "$DL_LOG" 2>&1 &
  echo $! > "$DL_PID"
  echo "started pid=$(cat "$DL_PID"), log=$DL_LOG"
  sleep 15
  echo "-- 15 秒后 --"
  if kill -0 "$(cat "$DL_PID")" 2>/dev/null; then echo "still running"; else echo "process exited (check log)"; fi
  tail -12 "$DL_LOG" 2>/dev/null
  du -sh "$MODELS_ROOT"/Qwen3-0.6B "$MODELS_ROOT"/bert-base-uncased 2>/dev/null
  echo
  echo "### 下载已在后台启动；再跑本脚本查看进度"
  exit 0
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
