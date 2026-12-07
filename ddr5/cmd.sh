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
  echo "curl_ca=${CURL_CA_BUNDLE:-未设置} ssl_ca=${SSL_CERT_FILE:-未设置}"
  echo "-- 候选 CA bundle --"
  for f in /etc/pki/tls/certs/ca-bundle.crt \
           /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem \
           /etc/ssl/certs/ca-certificates.crt; do
    [ -f "$f" ] || continue
    echo "$f -> $(readlink -f "$f") | $(stat -c%s "$f") B | $(grep -c 'BEGIN CERTIFICATE' "$f") certs"
  done
  echo "-- 逐个试 CA --"
  CA=""
  for f in "${CURL_CA_BUNDLE:-}" "${REQUESTS_CA_BUNDLE:-}" "${SSL_CERT_FILE:-}" \
           /etc/pki/tls/certs/ca-bundle.crt \
           /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem \
           /etc/ssl/certs/ca-certificates.crt; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    if SSL_CERT_FILE="$f" python3 -c "import urllib.request; urllib.request.urlopen('https://modelscope.cn/api/v1/models/Qwen/Qwen3-0.6B', timeout=20).read(16)" 2>/tmp/ca_probe_err; then
      CA="$f"
      echo "可用: $f"
      break
    else
      echo "不可用: $f ($(tail -1 /tmp/ca_probe_err))"
    fi
  done
  if [ -z "$CA" ]; then
    echo "-- 系统 CA 不含代理 CA，尝试从代理取回证书链 --"
    # 代理地址仅在本地变量里用，不回显、不进 xtrace
    set +x
    proxy_url="${https_proxy:-${http_proxy:-${HTTPS_PROXY:-${HTTP_PROXY:-}}}}"
    hostport="${proxy_url#*://}"
    hostport="${hostport%%/*}"
    hostport="${hostport##*@}"
    echo "代理: 已从环境变量取得"
    HAVE_PROXY=0
    if [ -n "$hostport" ] && command -v openssl >/dev/null 2>&1; then
      HAVE_PROXY=1
      openssl s_client -proxy "$hostport" -connect modelscope.cn:443 \
        -servername modelscope.cn -showcerts </dev/null \
        >/tmp/ms_chain.txt 2>/tmp/ms_chain.err || true
      awk '/BEGIN CERTIFICATE/{f=1} f{print} /END CERTIFICATE/{f=0; print ""}' \
        /tmp/ms_chain.txt > /tmp/proxy_chain.pem
    fi
    set -x
    if [ "$HAVE_PROXY" -eq 1 ]; then
      echo "取回证书链 $(grep -c 'BEGIN CERTIFICATE' /tmp/proxy_chain.pem 2>/dev/null || echo 0) 张"
      if [ -s /tmp/proxy_chain.pem ] && \
         SSL_CERT_FILE=/tmp/proxy_chain.pem python3 -c "import urllib.request; urllib.request.urlopen('https://modelscope.cn/api/v1/models/Qwen/Qwen3-0.6B', timeout=20).read(16)" 2>/tmp/ca_probe_err; then
        CA=/tmp/proxy_chain.pem
        echo "可用: $CA（代理证书链）"
      else
        echo "代理证书链校验失败: $(tail -1 /tmp/ca_probe_err 2>/dev/null)"
        echo "openssl: $(tail -1 /tmp/ms_chain.err 2>/dev/null)"
      fi
    else
      echo "取不到代理地址或没有 openssl"
    fi
  fi
  if [ -n "$CA" ]; then
    export SSL_CERT_FILE="$CA" REQUESTS_CA_BUNDLE="$CA" CURL_CA_BUNDLE="$CA"
    echo "TLS: 使用 $CA 校验"
  else
    echo "没有可用的 CA bundle，停止下载"
    exit 2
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
