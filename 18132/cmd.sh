#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**（后台）。18132 venv 安装第二轮（修两处）：
#   1) torch 安装：--index-url 只指 pytorch 时 numpy 等依赖找不到 → 加 --extra-index-url pypi
#   2) vllm==0.23.0 直接 pip install 解析依赖 10 分钟无进展（stuck，部分 aarch64 无 wheel）
#      → 改 --no-deps 装 vllm wheel + 显式基础依赖；每步 timeout 防挂死。
#   先杀掉上一轮挂住的 installer/pip，再后台跑；结束时写 done。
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
  echo "### 写入：venv 安装第二轮（修 torch 索引 + vllm --no-deps）"
  echo

  echo "===== 1. 杀掉上一轮挂住的安装进程 ====="
  for p in $(pgrep -f '_venv_setup_18132\.sh' 2>/dev/null); do echo "kill setup $p"; kill "$p" 2>/dev/null || true; done
  for p in $(pgrep -f 'pip install.*vllm==0\.23\.0' 2>/dev/null); do echo "kill pip $p"; kill "$p" 2>/dev/null || true; done
  sleep 1
  for p in $(pgrep -f '_venv_setup_18132\.sh|pip install.*vllm' 2>/dev/null); do echo "force kill $p"; kill -9 "$p" 2>/dev/null || true; done
  rm -rf /tmp/pip-metadata-* /tmp/pip-install-* /tmp/pip-ephem-wheel-cache-* /tmp/pip-build-tracker-* 2>/dev/null || true
  echo "残留: $(pgrep -af '_venv_setup|pip install' 2>/dev/null | head -3 || echo 无)"
  echo

  echo "===== 2. 启动第二轮后台安装 ====="
  cat > /home/qch/_venv_setup_18132.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
exec 9>/home/qch/.venv_setup.lock
flock -n 9 || { echo "another installer running, exit"; exit 0; }
CA_PEM=/home/qch/env/proxy_ca.pem
export SSL_CERT_FILE="$CA_PEM" REQUESTS_CA_BUNDLE="$CA_PEM" CURL_CA_BUNDLE="$CA_PEM" PIP_CERT="$CA_PEM"
VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
echo "== $(date -u +%FT%TZ) start (ca=$CA_PEM)"
PY="$VENV_VLLM/bin/python"; PIPBIN="$VENV_VLLM/bin/pip"

if "$PY" -c 'import torch; assert torch.cuda.is_available()' 2>/dev/null; then
  echo "torch 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) step1: pip upgrade"
  timeout 180 "$PIPBIN" install -U pip wheel --cert "$CA_PEM" 2>&1 | tail -2
  echo "== $(date -u +%FT%TZ) step2: torch 2.11.0+cu130 (pytorch index + pypi extra)"
  timeout 1500 "$PIPBIN" install --cert "$CA_PEM" \
    --index-url https://download.pytorch.org/whl/cu130 \
    --extra-index-url https://pypi.org/simple \
    torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0 2>&1 | tail -8
  echo "torch_rc=$?"
  "$PY" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available())' 2>&1 | tail -2
fi

if "$PY" -c 'import vllm' 2>/dev/null; then
  echo "vllm 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) step3: vllm 0.23.0 --no-deps"
  timeout 600 "$PIPBIN" install --cert "$CA_PEM" --no-deps vllm==0.23.0 2>&1 | tail -5
  echo "vllm_rc=$?"
  echo "== $(date -u +%FT%TZ) step4: vllm 基础依赖"
  timeout 900 "$PIPBIN" install --cert "$CA_PEM" \
    'transformers>=4.56.0' tokenizers safetensors protobuf fastapi uvicorn aiohttp openai \
    pydantic prometheus-client prometheus-fastapi-instrumentator msgspec pyzmq einops \
    cloudpickle py-cpuinfo psutil sentencepiece tiktoken blake3 cachetools regex tqdm \
    requests pillow pyyaml filelock typing-extensions ninja depyf partial-json-parser \
    python-json-logger setproctitle huggingface-hub 2>&1 | tail -6
  echo "deps_rc=$?"
  "$PY" -c 'import vllm, transformers, torch; print("vllm", vllm.__version__, "transformers", transformers.__version__)' 2>&1 | tail -3
fi

if "$VENV_TF/bin/python" -c 'import tensorflow as tf' 2>/dev/null; then
  echo "tf 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) step5: venv-tf TF 2.15.1"
  timeout 180 "$VENV_TF/bin/pip" install -U pip wheel --cert "$CA_PEM" 2>&1 | tail -2
  timeout 900 "$VENV_TF/bin/pip" install --cert "$CA_PEM" 'numpy<2' tensorflow==2.15.1 2>&1 | tail -6
  echo "tf_rc=$?"
  "$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -3
fi

date -u +%FT%TZ > /home/qch/venv_install.done
echo "== ALL DONE $(date -u +%FT%TZ)"
EOS
  chmod +x /home/qch/_venv_setup_18132.sh
  rm -f /home/qch/venv_install.done
  : > /home/qch/venv_install.log
  nohup /home/qch/_venv_setup_18132.sh > /home/qch/venv_install.log 2>&1 &
  echo $! > /home/qch/venv_install.pid
  echo "started pid=$(cat /home/qch/venv_install.pid)"
  sleep 10
  kill -0 "$(cat /home/qch/venv_install.pid)" 2>/dev/null && echo "still running" || echo "exited early"
  tail -8 /home/qch/venv_install.log 2>/dev/null
  echo
  echo "### 完成：第二轮安装已启动；再跑此脚本查看进度"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
