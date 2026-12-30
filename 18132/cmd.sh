#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入**（后台）。18132 离线安装 venv（不依赖代理/外网）：
#   1) 检查 tar 包 /home/qch/transfer/xhs-18132-wheels-arm64.tar.gz（未上传就只提示退出）
#   2) 解包到 /home/qch/wheels/
#   3) 杀旧安装进程，建两个 venv 并 --no-index --find-links 离线安装：
#        venv-vllm : wheelhouse.arm  (torch 2.11.0+cu130 + vllm 0.23.0 + transformers)
#        venv-tf   : wheelhouse-tf   (tensorflow 2.15.1 + numpy<2)
#   4) 写 done；再跑本脚本看进度/结果（幂等：已装好跳过、在跑只打状态）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

TARBALL=/home/qch/transfer/xhs-18132-wheels-arm64.tar.gz
WHEELS_DIR=/home/qch/wheels
VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
INST_LOG=/home/qch/venv_install.log
INST_PID=/home/qch/venv_install.pid
INST_DONE=/home/qch/venv_install.done

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：离线 wheel 安装 venv"
  echo

  echo "===== 0. 状态 ====="
  if [[ -f "$TARBALL" ]]; then
    echo "tarball: $(ls -l "$TARBALL" | awk '{print $5" bytes "$6" "$7" "$8}')"
  else
    echo "TARBALL MISSING: $TARBALL"
    ls -la /home/qch/transfer/ 2>/dev/null | head -10
  fi
  RUNNING_PID=""
  if [[ -f "$INST_PID" ]] && kill -0 "$(cat "$INST_PID" 2>/dev/null)" 2>/dev/null; then
    RUNNING_PID=$(cat "$INST_PID")
    echo "INSTALL RUNNING pid=$RUNNING_PID"
    tail -15 "$INST_LOG" 2>/dev/null
    # 判断运行中的 setup 脚本是不是离线版（含 --no-index）；旧在线版则杀掉换离线版
    if ! grep -q -- '--no-index' /home/qch/_venv_setup_18132.sh 2>/dev/null; then
      echo "-- 运行中的是在线安装（旧版，走代理），将杀掉并改跑离线安装 --"
      kill "$RUNNING_PID" 2>/dev/null || true
      for p in $(pgrep -f '_venv_setup_18132\.sh' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
      for p in $(pgrep -f 'pip install' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
      sleep 1
      for p in $(pgrep -f '_venv_setup_18132\.sh|pip install' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
      RUNNING_PID=""
    else
      echo
      echo "### 离线安装进行中，稍后再跑本脚本"
      exit 0
    fi
  fi
  if [[ -f "$INST_DONE" ]]; then
    echo "INSTALL DONE $(cat "$INST_DONE")"
    for v in "$VENV_VLLM" "$VENV_TF"; do
      echo "[$v]"
      "$v/bin/pip" list 2>/dev/null | grep -iE '^(torch|torchvision|torchaudio|vllm|transformers|tensorflow|numpy) ' || true
    done
    [[ -x "$VENV_VLLM/bin/python" ]] && "$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else "")' 2>&1 | tail -2
    [[ -x "$VENV_VLLM/bin/python" ]] && "$VENV_VLLM/bin/python" -c 'import vllm, transformers; print("vllm", vllm.__version__, "transformers", transformers.__version__)' 2>&1 | tail -2
    [[ -x "$VENV_TF/bin/python" ]] && "$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -2
    echo
    echo "### 已经装完；如需重装 rm $INST_DONE 再跑"
    exit 0
  fi
  if [[ ! -f "$TARBALL" ]]; then
    echo
    echo "### 等 tar 包上传（$TARBALL）；上传后重跑本脚本即可"
    exit 0
  fi
  echo

  echo "===== 1. 清理旧安装进程 ====="
  for p in $(pgrep -f '_venv_setup_18132\.sh' 2>/dev/null); do echo "kill setup $p"; kill "$p" 2>/dev/null || true; done
  for p in $(pgrep -f 'pip install' 2>/dev/null); do echo "kill pip $p"; kill "$p" 2>/dev/null || true; done
  sleep 1
  for p in $(pgrep -f '_venv_setup_18132\.sh|pip install' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af '_venv_setup|pip install' 2>/dev/null | head -3 || echo 无)"
  echo

  echo "===== 2. 解包 wheel ====="
  mkdir -p "$WHEELS_DIR"
  if [[ -d "$WHEELS_DIR/wheelhouse.arm" && -d "$WHEELS_DIR/wheelhouse-tf" \
        && "$WHEELS_DIR/wheelhouse.arm" -nt "$TARBALL" && "$WHEELS_DIR/wheelhouse-tf" -nt "$TARBALL" ]]; then
    echo "已解包且比 tar 新，跳过解包"
  else
    tar -xzf "$TARBALL" -C "$WHEELS_DIR" 2>&1 | tail -3
    echo "extract_rc=$?"
  fi
  echo "wheelhouse.arm: $(ls "$WHEELS_DIR/wheelhouse.arm" 2>/dev/null | wc -l) files, $(du -sh "$WHEELS_DIR/wheelhouse.arm" 2>/dev/null | cut -f1)"
  echo "wheelhouse-tf : $(ls "$WHEELS_DIR/wheelhouse-tf" 2>/dev/null | wc -l) files, $(du -sh "$WHEELS_DIR/wheelhouse-tf" 2>/dev/null | cut -f1)"
  echo "-- glibc（manylinux_2_34 wheel 需要 >=2.34）--"
  ldd --version | head -1
  echo

  echo "===== 3. 启动后台离线安装 ====="
  cat > /home/qch/_venv_setup_18132.sh <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
exec 9>/home/qch/.venv_setup.lock
flock -n 9 || { echo "another installer running, exit"; exit 0; }
WHEELS_DIR=/home/qch/wheels
VENV_VLLM=/home/qch/venv-vllm
VENV_TF=/home/qch/venv-tf
export PIP_NO_INDEX=1 PIP_FIND_LINKS="$WHEELS_DIR/wheelhouse.arm"
echo "== $(date -u +%FT%TZ) start (offline)"

echo "== $(date -u +%FT%TZ) step1: venv-vllm recreate"
rm -rf "$VENV_VLLM"
python3 -m venv "$VENV_VLLM"
PY="$VENV_VLLM/bin/python"; PIPBIN="$VENV_VLLM/bin/pip"
echo "== $(date -u +%FT%TZ) step2: install torch 2.11.0+cu130 + vllm 0.23.0 (offline)"
timeout 1200 "$PIPBIN" install --no-index --find-links "$WHEELS_DIR/wheelhouse.arm" \
  torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0 2>&1 | tail -10
echo "torch_rc=$?"
"$PY" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available())' 2>&1 | tail -2

echo "== $(date -u +%FT%TZ) step3: install vllm 0.23.0 (offline)"
timeout 900 "$PIPBIN" install --no-index --find-links "$WHEELS_DIR/wheelhouse.arm" \
  vllm==0.23.0 2>&1 | tail -12
echo "vllm_rc=$?"
if ! "$PY" -c 'import vllm' 2>/dev/null; then
  echo "== 回退：vllm --no-deps + transformers + 关键依赖（离线）"
  timeout 300 "$PIPBIN" install --no-index --find-links "$WHEELS_DIR/wheelhouse.arm" --no-deps vllm==0.23.0 2>&1 | tail -3
  timeout 600 "$PIPBIN" install --no-index --find-links "$WHEELS_DIR/wheelhouse.arm" \
    transformers==4.57.6 tokenizers safetensors protobuf fastapi uvicorn aiohttp openai \
    pydantic prometheus-client msgspec pyzmq einops cloudpickle py-cpuinfo psutil \
    sentencepiece tiktoken blake3 cachetools regex tqdm requests pillow pyyaml \
    filelock typing-extensions ninja depyf partial-json-parser python-json-logger \
    setproctitle huggingface-hub 2>&1 | tail -8
fi
"$PY" -c 'import vllm, transformers, torch; print("vllm", vllm.__version__, "transformers", transformers.__version__)' 2>&1 | tail -3

echo "== $(date -u +%FT%TZ) step4: venv-tf recreate"
rm -rf "$VENV_TF"
python3 -m venv "$VENV_TF"
echo "== $(date -u +%FT%TZ) step5: install tensorflow 2.15.1 (offline)"
PIP_TF="$VENV_TF/bin/pip"
timeout 900 "$PIP_TF" install --no-index --find-links "$WHEELS_DIR/wheelhouse-tf" \
  'numpy<2' tensorflow==2.15.1 2>&1 | tail -10
echo "tf_rc=$?"
"$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -3

date -u +%FT%TZ > /home/qch/venv_install.done
echo "== ALL DONE $(date -u +%FT%TZ)"
EOS
  chmod +x /home/qch/_venv_setup_18132.sh
  rm -f "$INST_DONE"
  : > "$INST_LOG"
  nohup /home/qch/_venv_setup_18132.sh > "$INST_LOG" 2>&1 &
  echo $! > "$INST_PID"
  echo "started pid=$(cat "$INST_PID")"
  sleep 10
  kill -0 "$(cat "$INST_PID")" 2>/dev/null && echo "still running" || echo "exited early"
  tail -10 "$INST_LOG" 2>/dev/null
  echo
  echo "### 完成：离线安装已启动；再跑此脚本查看进度"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
