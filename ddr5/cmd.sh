#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：写入。从 ModelScope / GitCode 下载三个模型到 /home/qch/models。
#       只创建模型目录和文件，不改系统配置。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

MODELS_ROOT="/home/qch/models"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 三模型下载"
  echo

  set -x

  # ---- 命令开始 ----

  echo "== 1. 环境 =="
  set +x
  . /home/qch/env/set_proxy.sh >/dev/null 2>&1 || echo "source set_proxy.sh 失败"
  set -x
  echo "http_proxy=${http_proxy:+已设置} https_proxy=${https_proxy:+已设置} no_proxy=${no_proxy:+已设置}"
  CA=""
  for f in /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem \
           /etc/pki/tls/certs/ca-bundle.crt \
           /etc/ssl/certs/ca-certificates.crt; do
    if [ -f "$f" ]; then CA="$f"; break; fi
  done
  if [ -n "$CA" ]; then
    export SSL_CERT_FILE="$CA" REQUESTS_CA_BUNDLE="$CA" CURL_CA_BUNDLE="$CA"
    echo "CA bundle: $CA"
  else
    echo "未找到系统 CA bundle"
  fi
  df -h /home | tail -1
  mkdir -p "$MODELS_ROOT"
  ls -ld "$MODELS_ROOT"

  echo "== 2. Qwen3-0.6B + bert-base-uncased（ModelScope，逐文件 sha256） =="
  MODELS_ROOT="$MODELS_ROOT" python3 "$DIR/fetch_modelscope.py"
  RC_MS=$?
  echo "modelscope rc=$RC_MS"

  echo "== 3. din_mmoe（GitCode LFS，逐片 sha256，拼接解压） =="
  DEST="$MODELS_ROOT/din_mmoe" python3 "$DIR/din_lfs_fetch.py"
  RC_MMOE=$?
  echo "mmoe rc=$RC_MMOE"

  echo "== 4. 结果 =="
  du -sh "$MODELS_ROOT"/* 2>/dev/null
  ls -l "$MODELS_ROOT/din_mmoe/saved_model/1" 2>/dev/null
  echo "modelscope=$RC_MS mmoe=$RC_MMOE"

  # ---- 命令结束 ----

  set +x
  [ "$RC_MS" -eq 0 ] && [ "$RC_MMOE" -eq 0 ]
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
