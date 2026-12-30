#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**（后台）。18132 建两个宿主机 venv（不走容器，L20 驱动直接可用）：
#   /home/qch/venv-vllm : torch 2.11.0+cu130 + vllm 0.23.0（Qwen3-0.6B / BERT 共用，transformers）
#   /home/qch/venv-tf   : tensorflow 2.15.1（din_mmoe，CPU wheel）
#   后台跑，脚本立即返回；再跑一次本脚本看进度/结果。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
INST_LOG=/home/qch/venv_install.log
INST_PID=/home/qch/venv_install.pid
INST_DONE=/home/qch/venv_install.done

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：后台建 venv-vllm（torch cu130 + vllm 0.23.0）与 venv-tf（TF 2.15.1）"
  echo

  echo "===== 0. 模型下载 / 环境状态 ====="
  if [[ -f /home/qch/models/download.pid ]] && kill -0 "$(cat /home/qch/models/download.pid)" 2>/dev/null; then
    echo "models download RUNNING pid=$(cat /home/qch/models/download.pid)"
  elif [[ -f /home/qch/models/download.done ]]; then
    echo "models download DONE $(cat /home/qch/models/download.done)"
  else
    echo "models download 未运行"
  fi
  du -sh /home/qch/models/Qwen3-0.6B /home/qch/models/bert-base-uncased /home/qch/models/din_mmoe 2>/dev/null
  tail -3 /home/qch/models/download.log 2>/dev/null
  echo

  echo "===== 1. venv 安装状态 ====="
  if [[ -f "$INST_PID" ]] && kill -0 "$(cat "$INST_PID")" 2>/dev/null; then
    echo "venv install RUNNING pid=$(cat "$INST_PID")"
    tail -20 "$INST_LOG" 2>/dev/null
    echo
    echo "### 安装进行中，稍后再跑本脚本"
    exit 0
  fi
  if [[ -f "$INST_DONE" ]]; then
    echo "venv install 已结束: $(cat "$INST_DONE" 2>/dev/null | head -2)"
    echo "-- 关键包 --"
    for v in "$VENV_VLLM" "$VENV_TF"; do
      echo "[$v]"
      [[ -x "$v/bin/pip" ]] && "$v/bin/pip" list 2>/dev/null | grep -iE '^(torch|torchvision|torchaudio|vllm|transformers|tensorflow|numpy) ' || echo "(无 pip/包)"
    done
    echo "-- 冒烟（快速）--"
    [[ -x "$VENV_VLLM/bin/python" ]] && "$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda avail", torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else "")' 2>&1 | tail -2
    [[ -x "$VENV_TF/bin/python" ]] && "$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -2
    echo
    echo "### 若上一轮失败可 rm $INST_DONE 重跑"
    exit 0
  fi

  echo "===== 2. 启动后台安装 ====="
  cat > /home/qch/_venv_setup_18132.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
hostport="${https_proxy#http://}"; hostport="${hostport#https://}"; hostport="${hostport%%/*}"
openssl s_client -proxy "$hostport" -connect pypi.org:443 -servername pypi.org -showcerts </dev/null 2>/dev/null | \
  awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{p=0}' > /tmp/proxy_chain.pem || true
if [[ -s /tmp/proxy_chain.pem ]]; then
  export SSL_CERT_FILE=/tmp/proxy_chain.pem REQUESTS_CA_BUNDLE=/tmp/proxy_chain.pem CURL_CA_BUNDLE=/tmp/proxy_chain.pem
  export PIP_CERT=/tmp/proxy_chain.pem
fi
echo "== $(date -u +%FT%TZ) pip cert=${PIP_CERT:-none}"

echo "== $(date -u +%FT%TZ) create venv-vllm (py3.11)"
python3 -m venv "$VENV_VLLM"
"$VENV_VLLM/bin/pip" install -U pip wheel 2>&1 | tail -2
echo "== install torch 2.11.0+cu130"
"$VENV_VLLM/bin/pip" install --index-url https://download.pytorch.org/whl/cu130 \
  torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0 2>&1 | tail -8
echo "torch_rc=$?"
"$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available())' 2>&1 | tail -2

echo "== install vllm 0.23.0"
"$VENV_VLLM/bin/pip" install vllm==0.23.0 2>&1 | tail -15
echo "vllm_rc=$?"
if ! "$VENV_VLLM/bin/python" -c 'import vllm; print("vllm", vllm.__version__)' 2>&1 | tail -2; then
  echo "== vllm 完整依赖失败，重试 --no-deps + 基础依赖"
  "$VENV_VLLM/bin/pip" install --no-deps vllm==0.23.0 2>&1 | tail -3
  "$VENV_VLLM/bin/pip" install 'transformers>=4.56.0' tokenizers safetensors protobuf fastapi aiohttp openai pydantic prometheus-client msgspec pyzmq einops cloudpickle 2>&1 | tail -5
fi
"$VENV_VLLM/bin/python" -c 'import vllm, transformers, torch; print("vllm", vllm.__version__, "transformers", transformers.__version__)' 2>&1 | tail -2

echo "== $(date -u +%FT%TZ) create venv-tf (TF 2.15.1)"
python3 -m venv "$VENV_TF"
"$VENV_TF/bin/pip" install -U pip wheel 2>&1 | tail -2
"$VENV_TF/bin/pip" install 'numpy<2' tensorflow==2.15.1 2>&1 | tail -8
echo "tf_rc=$?"
"$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -2

date -u +%FT%TZ > /home/qch/venv_install.done
echo "== ALL DONE $(date -u +%FT%TZ)"
EOS
  chmod +x /home/qch/_venv_setup_18132.sh
  rm -f "$INST_DONE" "$INST_PID"
  : > "$INST_LOG"
  nohup /home/qch/_venv_setup_18132.sh > "$INST_LOG" 2>&1 &
  echo $! > "$INST_PID"
  echo "started pid=$(cat "$INST_PID"), log=$INST_LOG"
  sleep 12
  if kill -0 "$(cat "$INST_PID")" 2>/dev/null; then echo "still running"; else echo "exited early"; fi
  tail -12 "$INST_LOG" 2>/dev/null
  echo
  echo "### venv 安装已在后台启动；再跑本脚本查看进度"
  exit 0
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
