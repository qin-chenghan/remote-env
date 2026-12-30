#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读监控**。盯着 venv 安装进程直到结束（或超时），每 30s 打一行阶段+大小进度；
#   结束后打印完整结果 + 冒烟。纯只读，不启动/不杀任何进程。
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
MAX_WAIT="${MAX_WAIT:-3600}"   # 最多盯 60 分钟

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读监控：等 venv 安装结束（30s 一行，结束即退出）"
  echo

  start=$(date +%s)
  while :; do
    now=$(date +%s); elapsed=$((now - start))
    running=0
    [[ -f "$INST_PID" ]] && kill -0 "$(cat "$INST_PID" 2>/dev/null)" 2>/dev/null && running=1
    stage=$(grep -aE '^== ' "$INST_LOG" 2>/dev/null | tail -1 | sed 's/^== [0-9TZ-]* //')
    vsz=$(du -sm "$VENV_VLLM" 2>/dev/null | cut -f1)
    tsz=$(du -sm "$VENV_TF" 2>/dev/null | cut -f1)
    unpack=$(du -sm /tmp/pip-unpack-* 2>/dev/null | sort -rn | head -1 | cut -f1)
    echo "[$(date -u +%H:%M:%SZ) +${elapsed}s] running=$running done=$([[ -f "$INST_DONE" ]] && echo yes || echo no) venv=${vsz}MB tf=${tsz}MB pip-tmp=${unpack:-0}MB | ${stage:-（无阶段行）}"
    if [[ $running -eq 0 ]]; then break; fi
    if [[ $elapsed -ge $MAX_WAIT ]]; then
      echo "!! 达到 MAX_WAIT=${MAX_WAIT}s，仍在跑，停止监控"
      break
    fi
    sleep 30
  done

  echo
  echo "===== 最终状态 ====="
  echo "done: $(cat "$INST_DONE" 2>/dev/null || echo '(无)')"
  echo "-- venv_install.log 尾部 45 行 --"
  tail -45 "$INST_LOG" 2>/dev/null || echo "(无)"
  echo
  echo "-- 关键包 --"
  for v in "$VENV_VLLM" "$VENV_TF"; do
    echo "[$v]"
    [[ -x "$v/bin/pip" ]] && "$v/bin/pip" list 2>/dev/null | grep -iE '^(torch|torchvision|torchaudio|vllm|transformers|tensorflow|numpy) ' || echo "  (无 pip 或未装)"
  done
  echo
  echo "-- 冒烟 --"
  [[ -x "$VENV_VLLM/bin/python" ]] && "$VENV_VLLM/bin/python" -c 'import torch; print("torch", torch.__version__, "cuda", torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else "")' 2>&1 | tail -3
  [[ -x "$VENV_VLLM/bin/python" ]] && "$VENV_VLLM/bin/python" -c 'import vllm, transformers; print("vllm", vllm.__version__, "transformers", transformers.__version__)' 2>&1 | tail -3
  [[ -x "$VENV_TF/bin/python" ]] && "$VENV_TF/bin/python" -c 'import tensorflow as tf; print("tf", tf.__version__)' 2>&1 | tail -3
  echo
  echo "### 完成：监控"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
