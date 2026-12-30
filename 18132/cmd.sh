#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**（后台）。18132 venv 安装第三轮：上一轮卡在 torch 下载（经代理直连
#   download.pytorch.org 只有 ~48KB/s）。改用国内镜像：
#     torch/torchvision/torchaudio -> --find-links https://mirror.sjtu.edu.cn/pytorch-wheels/cu130/
#     其它依赖 -> --index-url https://mirrors.aliyun.com/pypi/simple (extra pypi.org)
#   先杀旧进程，再测一下 SJTU 在 18132 经代理的速度，然后后台装。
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
  echo "### 写入：venv 第三轮（SJTU pytorch-wheels 镜像 + 阿里云 pypi 镜像）"
  echo

  echo "===== 1. 杀掉旧安装进程 ====="
  for p in $(pgrep -f '_venv_setup_18132\.sh' 2>/dev/null); do echo "kill setup $p"; kill "$p" 2>/dev/null || true; done
  for p in $(pgrep -f 'pip install' 2>/dev/null); do echo "kill pip $p"; kill "$p" 2>/dev/null || true; done
  sleep 1
  for p in $(pgrep -f '_venv_setup_18132\.sh|pip install' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  rm -rf /tmp/pip-* /tmp/tmp* 2>/dev/null || true
  echo "残留: $(pgrep -af '_venv_setup|pip install' 2>/dev/null | head -3 || echo 无)"
  echo

  echo "===== 2. 镜像速度测试（经代理）====="
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  export SSL_CERT_FILE=/home/qch/env/proxy_ca.pem CURL_CA_BUNDLE=/home/qch/env/proxy_ca.pem
  for u in \
    "https://mirror.sjtu.edu.cn/pytorch-wheels/cu130/torch-2.11.0%2Bcu130-cp311-cp311-manylinux_2_28_aarch64.whl" \
    "https://mirrors.aliyun.com/pypi/simple/vllm/" \
    "https://mirrors.aliyun.com/pypi/simple/transformers/" ; do
    echo -n "$u -> "
    curl -sL --max-time 12 -r 0-2097151 -o /dev/null -w 'code=%{http_code} speed=%{speed_download} B/s size=%{size_download}\n' "$u" 2>&1 || echo "fail"
  done
  echo

  echo "===== 3. 启动第三轮后台安装 ====="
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
echo "== $(date -u +%FT%TZ) start"
PY="$VENV_VLLM/bin/python"; PIPBIN="$VENV_VLLM/bin/pip"
IDX=(--cert "$CA_PEM" --index-url https://mirrors.aliyun.com/pypi/simple --trusted-host mirrors.aliyun.com --extra-index-url https://pypi.org/simple)
SJTU=(--find-links https://mirror.sjtu.edu.cn/pytorch-wheels/cu130/ --trusted-host mirror.sjtu.edu.cn)

if "$PY" -c 'import torch; assert torch.cuda.is_available()' 2>/dev/null; then
  echo "torch 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) step1: pip upgrade"
  timeout 180 "$PIPBIN" install -U pip wheel "${IDX[@]}" 2>&1 | tail -2
  echo "== $(date -u +%FT%TZ) step2: torch 2.11.0+cu130 (sjtu find-links + aliyun index)"
  timeout 1500 "$PIPBIN" install "${IDX[@]}" "${SJTU[@]}" \
    torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0 2>&1 | tail -10
  echo "torch_rc=$?"
  "$PY" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available())' 2>&1 | tail -2
fi

if "$PY" -c 'import vllm' 2>/dev/null; then
  echo "vllm 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) step3: vllm 0.23.0 --no-deps"
  timeout 600 "$PIPBIN" install "${IDX[@]}" --no-deps vllm==0.23.0 2>&1 | tail -5
  echo "vllm_rc=$?"
  echo "== $(date -u +%FT%TZ) step4: vllm 基础依赖"
  timeout 900 "$PIPBIN" install "${IDX[@]}" \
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
  timeout 180 "$VENV_TF/bin/pip" install -U pip wheel "${IDX[@]}" 2>&1 | tail -2
  timeout 900 "$VENV_TF/bin/pip" install "${IDX[@]}" 'numpy<2' tensorflow==2.15.1 2>&1 | tail -6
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
  tail -10 /home/qch/venv_install.log 2>/dev/null
  echo
  echo "### 完成：第三轮安装已启动；再跑此脚本查看进度"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
