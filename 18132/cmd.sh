#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。step2 torch 卡住诊断：pip 进程 / 连接 / 下载临时文件 / pip cache 大小增长，
#   并直连测一个 torch whl URL 的速度（走代理）判断是下载慢还是代理挂。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：torch 下载卡住诊断"
  echo

  echo "===== 1. 进程 ====="
  ps -eo pid,etime,pcpu,stat,args | grep -E 'pip|_venv_setup|python3 ' | grep -v grep | head -12
  echo

  echo "===== 2. 网络连接（pip 的）====="
  ss -tnp 2>/dev/null | grep -E 'pip|python' | head -10 || (netstat -tnp 2>/dev/null | grep -E 'pip|python' | head -10) || echo "(无)"
  echo

  echo "===== 3. pip 下载进度（缓存/临时目录增长）====="
  c1=$(du -sm /root/.cache/pip 2>/dev/null | cut -f1); v1=$(du -sm /home/qch/venv-vllm 2>/dev/null | cut -f1)
  t1=$(ls -t /tmp/pip-* 2>/dev/null | head -3 | tr '\n' ' ')
  echo "pip cache=${c1}MB venv=${v1}MB tmp=$t1"
  sleep 8
  c2=$(du -sm /root/.cache/pip 2>/dev/null | cut -f1); v2=$(du -sm /home/qch/venv-vllm 2>/dev/null | cut -f1)
  echo "8s后: pip cache=${c2}MB (delta $((c2-c1))) venv=${v2}MB (delta $((v2-v1)))"
  echo "-- /tmp/pip-* 大小 --"
  for d in /tmp/pip-*/; do echo "$(du -sm "$d" 2>/dev/null | cut -f1)MB $d"; done 2>/dev/null | sort -rn | head -8
  echo "-- 最近写入的大文件 --"
  find /tmp /root/.cache/pip /home/qch/venv-vllm -type f -mmin -3 -size +1M 2>/dev/null | head -10 | while read -r f; do echo "$(stat -c '%s %y' "$f") $f"; done
  echo

  echo "===== 4. 直接测 torch whl 下载速度（走代理，5 秒）====="
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  export SSL_CERT_FILE=/home/qch/env/proxy_ca.pem CURL_CA_BUNDLE=/home/qch/env/proxy_ca.pem
  URL="https://download.pytorch.org/whl/cu130/torch-2.11.0%2Bcu130-cp311-cp311-manylinux_2_28_aarch64.whl"
  timeout 12 curl -sL --max-time 10 -r 0-5242879 -o /tmp/torch_speed.bin -w 'curl speed=%{speed_download} B/s size=%{size_download} code=%{http_code}\n' "$URL" || echo "curl 超时/失败"
  rm -f /tmp/torch_speed.bin
  echo "-- 代理是否还在（curl pypi 首页）--"
  curl -sIL --max-time 10 -o /dev/null -w 'pypi http=%{http_code} time=%{time_total}s\n' https://pypi.org/simple/ || echo "pypi 不通"
  curl -sIL --max-time 10 -o /dev/null -w 'pytorch-index http=%{http_code} time=%{time_total}s\n' https://download.pytorch.org/whl/cu130/torch/ || echo "pytorch index 不通"
  echo

  echo "===== 5. 日志 ====="
  tail -20 /home/qch/venv_install.log 2>/dev/null

  echo
  echo "### 完成：torch 下载诊断"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
