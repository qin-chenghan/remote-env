#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**（后台）。修复 SSL 问题后重跑 venv 安装：
#   根因：代理 TLS MITM；之前用 /tmp/proxy_chain.pem 给 pip，pypi.org 的链不完整
#   （unable to get issuer certificate），且该文件被并发脚本互相覆盖。
#   修法：生成持久 CA 文件 /home/qch/env/proxy_ca.pem = 系统 CA bundle + 各主机经代理取到的证书链；
#   pip 显式 --cert，python 脚本用 SSL_CERT_FILE 指向它。先验证再后台安装。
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
  echo "### 写入：修 CA 后重跑 venv 安装"
  echo

  echo "===== 1. din_mmoe 完整性（已有文件）====="
  ls -la /home/qch/models/din_mmoe/saved_model/1/variables 2>/dev/null | head -5
  ls -la /home/qch/models/din_mmoe/saved_model.tar.gz 2>/dev/null
  echo "-- tar 列表（前 6 行）--"
  tar -tzf /home/qch/models/din_mmoe/saved_model.tar.gz 2>&1 | head -6
  echo "-- parts 目录 --"
  ls /home/qch/models/din_mmoe/parts 2>/dev/null | wc -l
  echo

  echo "===== 2. 构造持久 CA（系统 bundle + 经代理证书链）====="
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  hostport="${https_proxy#http://}"; hostport="${hostport#https://}"; hostport="${hostport%%/*}"
  mkdir -p /home/qch/env
  CA_PEM=/home/qch/env/proxy_ca.pem
  : > "$CA_PEM.new"
  for f in /etc/pki/tls/certs/ca-bundle.crt /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem; do
    [[ -f "$f" ]] && cat "$f" >> "$CA_PEM.new"
  done
  for host in pypi.org files.pythonhosted.org download.pytorch.org modelscope.cn gitcode.com mirrors.aliyun.com; do
    openssl s_client -proxy "$hostport" -connect "$host:443" -servername "$host" -showcerts </dev/null 2>/dev/null | \
      awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{p=0}' >> "$CA_PEM.new" || true
  done
  mv "$CA_PEM.new" "$CA_PEM"
  chmod 644 "$CA_PEM"
  echo "CA_PEM=$CA_PEM certs=$(grep -c 'BEGIN CERTIFICATE' "$CA_PEM")"

  echo "-- 用 CA_PEM 测 urllib 访问 pypi（经代理）--"
  SSL_CERT_FILE="$CA_PEM" REQUESTS_CA_BUNDLE="$CA_PEM" CURL_CA_BUNDLE="$CA_PEM" python3 - <<'PY'
import os, urllib.request
for u in ["https://pypi.org/simple/pip/", "https://download.pytorch.org/whl/cu130/torch/"]:
    try:
        r = urllib.request.urlopen(u, timeout=25)
        print("OK", r.status, u)
    except Exception as e:
        print("FAIL", repr(e)[:160], u)
PY
  echo "-- 用 CA_PEM 测 pip（无副作用：download wheel 到 /tmp）--"
  rm -rf /tmp/piptest && mkdir -p /tmp/piptest
  https_proxy="$https_proxy" http_proxy="$http_proxy" \
    /home/qch/venv-vllm/bin/pip download --no-deps --cert "$CA_PEM" -d /tmp/piptest wheel 2>&1 | tail -4
  echo "pip_test_rc=$?"
  ls /tmp/piptest 2>/dev/null | head -3
  echo

  echo "===== 3. 启动后台 venv 安装（用 CA_PEM）====="
  if [[ -f /home/qch/venv_install.pid ]] && kill -0 "$(cat /home/qch/venv_install.pid)" 2>/dev/null; then
    echo "已有安装进程在跑 pid=$(cat /home/qch/venv_install.pid); 退出"
    exit 0
  fi
  cat > /home/qch/_venv_setup_18132.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
CA_PEM=/home/qch/env/proxy_ca.pem
export SSL_CERT_FILE="$CA_PEM" REQUESTS_CA_BUNDLE="$CA_PEM" CURL_CA_BUNDLE="$CA_PEM" PIP_CERT="$CA_PEM"
VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
echo "== $(date -u +%FT%TZ) pip cert=$PIP_CERT"
PIP="--cert $CA_PEM"

echo "== $(date -u +%FT%TZ) venv-vllm: upgrade pip"
"$VENV_VLLM/bin/pip" install -U pip wheel $PIP 2>&1 | tail -2

echo "== $(date -u +%FT%TZ) torch 2.11.0+cu130"
"$VENV_VLLM/bin/pip" install $PIP --index-url https://download.pytorch.org/whl/cu130 \
  torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0 2>&1 | tail -6
echo "torch_rc=$?"
"$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available())' 2>&1 | tail -2

echo "== $(date -u +%FT%TZ) vllm 0.23.0"
"$VENV_VLLM/bin/pip" install $PIP vllm==0.23.0 2>&1 | tail -12
echo "vllm_rc=$?"
if ! "$VENV_VLLM/bin/python" -c 'import vllm' 2>&1 | tail -2; then
  echo "== 回退：--no-deps vllm + 基础依赖"
  "$VENV_VLLM/bin/pip" install $PIP --no-deps vllm==0.23.0 2>&1 | tail -3
  "$VENV_VLLM/bin/pip" install $PIP 'transformers>=4.56.0' tokenizers safetensors protobuf \
    fastapi aiohttp openai pydantic prometheus-client msgspec pyzmq einops cloudpickle 2>&1 | tail -5
fi
"$VENV_VLLM/bin/python" -c 'import vllm, transformers, torch; print("vllm", vllm.__version__, "transformers", transformers.__version__)' 2>&1 | tail -2

echo "== $(date -u +%FT%TZ) venv-tf: TF 2.15.1"
"$VENV_TF/bin/pip" install -U pip wheel $PIP 2>&1 | tail -2
"$VENV_TF/bin/pip" install $PIP 'numpy<2' tensorflow==2.15.1 2>&1 | tail -6
echo "tf_rc=$?"
"$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -2

date -u +%FT%TZ > /home/qch/venv_install.done
echo "== ALL DONE $(date -u +%FT%TZ)"
EOS
  chmod +x /home/qch/_venv_setup_18132.sh
  rm -f /home/qch/venv_install.done
  : > /home/qch/venv_install.log
  nohup /home/qch/_venv_setup_18132.sh > /home/qch/venv_install.log 2>&1 &
  echo $! > /home/qch/venv_install.pid
  echo "started pid=$(cat /home/qch/venv_install.pid)"
  sleep 12
  kill -0 "$(cat /home/qch/venv_install.pid)" 2>/dev/null && echo "still running" || echo "exited early"
  tail -15 /home/qch/venv_install.log 2>/dev/null
  echo
  echo "### 完成：CA 修复 + 后台安装已启动"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
