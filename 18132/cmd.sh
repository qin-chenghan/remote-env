#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**。18132：
#   1) 清理 din_mmoe 的临时文件（parts/ 剩余分片、*.part、失败重试留下的中间文件）；
#   2) 只读查看 venv 安装进度（不重复启动；安装进程在跑就只打状态退出）。
#   注：本脚本自身幂等，重复执行只会重复"清理+查看"，不会重复启动安装。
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
  echo "### 写入：清理临时文件 + 查看 venv 安装进度（不重复启动）"
  echo

  echo "===== 1. 清理 din_mmoe 临时文件 ====="
  D=/home/qch/models/din_mmoe
  echo "-- 清理前 --"
  du -sh "$D" "$D/parts" 2>/dev/null
  ls "$D/parts" 2>/dev/null | wc -l
  # 只删临时：parts 目录（分片临时区）与 *.part
  rm -rf "$D/parts"
  rm -f "$D"/*.part /home/qch/models/*.part 2>/dev/null || true
  echo "-- 清理后 --"
  ls -la "$D" 2>/dev/null | head -10
  du -sh "$D" 2>/dev/null
  echo "-- 保留的正式文件核对 --"
  ls -la "$D/saved_model/1/saved_model.pb" "$D/saved_model/1/variables/"* 2>/dev/null
  echo

  echo "===== 2. venv 安装进度（只读）====="
  if [[ -f "$INST_PID" ]] && kill -0 "$(cat "$INST_PID")" 2>/dev/null; then
    echo "INSTALL RUNNING pid=$(cat "$INST_PID") elapsed=$(ps -o etime= -p "$(cat "$INST_PID")" 2>/dev/null | tr -d ' ')"
  elif [[ -f "$INST_DONE" ]]; then
    echo "INSTALL DONE at $(cat "$INST_DONE" 2>/dev/null)"
  else
    echo "INSTALL 不在运行且无 done 标记（可能启动失败或未启动）"
  fi
  echo "-- log 尾部 25 行 --"
  tail -25 "$INST_LOG" 2>/dev/null || echo "(无 log)"
  echo "-- venv 包状态 --"
  for v in "$VENV_VLLM" "$VENV_TF"; do
    echo "[$v]"
    [[ -x "$v/bin/pip" ]] && "$v/bin/pip" list 2>/dev/null | grep -iE '^(torch|torchvision|torchaudio|vllm|transformers|tensorflow|numpy) ' || echo "  (无 pip 或未装)"
  done
  echo "-- 冒烟（安装已结束时）--"
  if [[ -f "$INST_DONE" ]]; then
    [[ -x "$VENV_VLLM/bin/python" ]] && "$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else "")' 2>&1 | tail -2
    [[ -x "$VENV_TF/bin/python" ]] && "$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -2
  fi
  echo

  echo "===== 3. 如未运行且未完成则启动（幂等；已有进程/已 done 不启动）====="
  if [[ -f "$INST_PID" ]] && kill -0 "$(cat "$INST_PID" 2>/dev/null)" 2>/dev/null; then
    echo "SKIP: install already running"
  elif [[ -f "$INST_DONE" ]]; then
    echo "SKIP: install already done"
  else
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
echo "== $(date -u +%FT%TZ) pip cert=$PIP_CERT"
PIP="--cert $CA_PEM"

if "$VENV_VLLM/bin/python" -c 'import torch; assert torch.cuda.is_available()' 2>/dev/null; then
  echo "torch 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) venv-vllm: upgrade pip"
  "$VENV_VLLM/bin/pip" install -U pip wheel $PIP 2>&1 | tail -2
  echo "== $(date -u +%FT%TZ) torch 2.11.0+cu130"
  "$VENV_VLLM/bin/pip" install $PIP --index-url https://download.pytorch.org/whl/cu130 \
    torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0 2>&1 | tail -6
  echo "torch_rc=$?"
  "$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available())' 2>&1 | tail -2
fi

if "$VENV_VLLM/bin/python" -c 'import vllm' 2>/dev/null; then
  echo "vllm 已就绪，跳过"
else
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
fi

if "$VENV_TF/bin/python" -c 'import tensorflow as tf' 2>/dev/null; then
  echo "tf 已就绪，跳过"
else
  echo "== $(date -u +%FT%TZ) venv-tf: TF 2.15.1"
  "$VENV_TF/bin/pip" install -U pip wheel $PIP 2>&1 | tail -2
  "$VENV_TF/bin/pip" install $PIP 'numpy<2' tensorflow==2.15.1 2>&1 | tail -6
  echo "tf_rc=$?"
  "$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -2
fi

date -u +%FT%TZ > /home/qch/venv_install.done
echo "== ALL DONE $(date -u +%FT%TZ)"
EOS
    chmod +x /home/qch/_venv_setup_18132.sh
    rm -f "$INST_DONE"
    : > "$INST_LOG"
    nohup /home/qch/_venv_setup_18132.sh > "$INST_LOG" 2>&1 &
    echo $! > "$INST_PID"
    echo "started pid=$(cat "$INST_PID")"
  fi
  echo

  echo "### 完成：清理 + 进度查看"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
