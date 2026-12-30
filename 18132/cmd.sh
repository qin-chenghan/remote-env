#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**（加一个下载进度查看）。18132 运行环境前置：Python/pip/venv、
#   docker 版本/镜像/配置/nvidia runtime、nvidia-container-toolkit、代理下 PyPI/torch 索引/docker registry 可达性。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：运行环境前置（Python / docker / nvidia runtime / 代理可达性）"
  echo

  echo "===== 0. 模型下载进度（只看）====="
  if [[ -f /home/qch/models/download.pid ]] && kill -0 "$(cat /home/qch/models/download.pid)" 2>/dev/null; then
    echo "download RUNNING pid=$(cat /home/qch/models/download.pid)"
  else
    echo "download pid 不在（可能已结束或未启动）"
  fi
  tail -6 /home/qch/models/download.log 2>/dev/null
  du -sh /home/qch/models/* 2>/dev/null
  echo

  echo "===== 1. Python / pip / venv ====="
  python3 --version 2>&1
  python3 -m pip --version 2>&1 | head -2
  python3 -c 'import venv; print("venv ok")' 2>&1
  ls -d /usr/bin/python3* 2>/dev/null
  echo "-- 已装的 python 包（关键）--"
  python3 -m pip list 2>/dev/null | grep -iE 'torch|transformers|vllm|tensorflow|numpy' | head -10 || echo "(无或 pip 不可用)"
  echo

  echo "===== 2. Docker ====="
  docker version 2>&1 | head -12
  echo "-- images --"
  timeout 25 docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' 2>&1 | head -20
  echo "-- containers --"
  timeout 25 docker ps -a --format '{{.Names}} {{.Image}} {{.Status}}' 2>&1 | head -10
  echo "-- daemon config --"
  cat /etc/docker/daemon.json 2>/dev/null || echo "(无 daemon.json)"
  echo "-- runtime --"
  docker info 2>/dev/null | grep -iE 'Runtimes|Default Runtime|Cgroup|Docker Root' | head -8
  echo "-- docker root dir 磁盘 --"
  df -h /var/lib/docker 2>/dev/null | tail -1
  echo "-- nvidia-container-toolkit --"
  command -v nvidia-container-runtime 2>/dev/null || echo "nvidia-container-runtime 不在 PATH"
  command -v nvidia-container-toolkit 2>/dev/null || true
  rpm -qa 2>/dev/null | grep -iE 'nvidia|container-toolkit|libnvidia' | head -10 || true
  ls -la /usr/libexec/nvidia-container-runtime 2>/dev/null || true
  echo

  echo "===== 3. GPU 现状 ====="
  nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader 2>&1 | head -3
  ls /dev/nvidia* 2>&1 | head -8
  lsmod | grep -E '^nvidia' | head -5
  echo

  echo "===== 4. 代理下外部源可达性（走代理链 CA）====="
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  hostport="${https_proxy#http://}"; hostport="${hostport#https://}"; hostport="${hostport%%/*}"
  rm -f /tmp/proxy_chain.pem
  openssl s_client -proxy "$hostport" -connect modelscope.cn:443 -servername modelscope.cn \
    -showcerts </dev/null 2>/dev/null | \
    awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{p=0}' > /tmp/proxy_chain.pem || true
  [[ -s /tmp/proxy_chain.pem ]] && export SSL_CERT_FILE=/tmp/proxy_chain.pem CURL_CA_BUNDLE=/tmp/proxy_chain.pem REQUESTS_CA_BUNDLE=/tmp/proxy_chain.pem
  for u in \
    "https://pypi.org/simple/torch/" \
    "https://download.pytorch.org/whl/cu130/torch/" \
    "https://download.pytorch.org/whl/cu128/torch/" \
    "https://mirrors.aliyun.com/pypi/simple/vllm/" \
    "https://registry-1.docker.io/v2/" \
    "https://nvcr.io/v2/" \
    "https://docker.mirrors.ustc.edu.cn/v2/" \
    "https://mirrors.aliyun.com/docker-ce/" ; do
    code=$(curl -sIL --max-time 15 -o /dev/null -w '%{http_code}' "$u" 2>&1)
    echo "$code  $u"
  done
  echo "-- pip 配置 --"
  cat /etc/pip.conf ~/.pip/pip.conf ~/.config/pip/pip.conf 2>/dev/null | head -10
  echo "-- 本机 python 能否走代理访问 pypi（用 urllib + 代理链 CA）--"
  python3 - <<'PY' 2>&1 | tail -2
import os, urllib.request
try:
    r=urllib.request.urlopen("https://pypi.org/simple/vllm/", timeout=20)
    print("pypi urllib OK", r.status)
except Exception as e:
    print("pypi urllib FAIL", repr(e)[:200])
PY
  echo

  echo "===== 5. 内核 / CPU 绑定 ====="
  uname -r
  nproc
  cat /sys/devices/system/cpu/cpu0/topology/core_id 2>/dev/null >/dev/null && echo "topology ok"
  echo "gcc: $(gcc --version 2>/dev/null | head -1)"

  echo
  echo "### 完成：运行环境前置探测"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
