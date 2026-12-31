#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。两件事：
#   1) 查 TF GPU 轮子安装状态（用户说执行了 install_tf_gpu.sh 但没日志——脚本只打 stdout，
#      本轮改成 tee 到 /home/qch/wheels-tf-gpu/install.log；没装完就重跑，后台）
#   2) Qwen maxbs 上一轮在 iter1 被打断（server 可能还占着 8848/GPU）→ 清残留后重跑（后台）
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
  echo "### 写入：TF GPU 轮子安装状态 + Qwen maxbs 续跑"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader | head -2
  echo "-- 残留 vllm/api_server 进程 --"
  pgrep -af 'vllm|api_server' | grep -v pgrep | head -10 || echo "(无)"
  echo "-- 端口 8848 --"
  (command -v ss >/dev/null && ss -ltnp 2>/dev/null | grep 8848) || true
  echo "-- TF GPU 相关状态 --"
  ls -la /home/qch/transfer/ 2>/dev/null | head -10
  ls -d /home/qch/wheels-tf-gpu /home/qch/venv-tf-gpu 2>&1
  ls /home/qch/wheels-tf-gpu 2>/dev/null | head -5
  ls /home/qch/venv-tf-gpu/bin 2>/dev/null | head -5
  [[ -x /home/qch/venv-tf-gpu/bin/python ]] && /home/qch/venv-tf-gpu/bin/python -c 'import tensorflow as tf; print("tf", tf.__version__, "gpus", tf.config.list_physical_devices("GPU"))' 2>&1 | tail -2 || echo "(venv-tf-gpu 未就绪)"
  echo "-- Qwen maxbs 目录 --"
  ls -la /home/qch/qwen_maxbs/logs 2>/dev/null | tail -6
  cat /home/qch/qwen_maxbs/done 2>/dev/null || echo "(qwen maxbs 未完成)"
  echo

  echo "===== 1. 清残留：杀掉被打断的 vllm server（只杀本机的 vllm.entrypoints 进程）====="
  for p in $(pgrep -f 'vllm.entrypoints.openai.api_server|vllm.entrypoints.cli.main' 2>/dev/null); do echo "kill $p"; kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints.openai.api_server|vllm.entrypoints.cli.main' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints' | grep -v pgrep | head -3 || echo 无)"
  sleep 2
  nvidia-smi --query-gpu=memory.used --format=csv,noheader
  echo

  echo "===== 2. TF GPU 轮子安装（若未装好，后台，tee 日志）====="
  TF_DONE=/home/qch/wheels-tf-gpu/done
  TF_LOG=/home/qch/wheels-tf-gpu/install.log
  mkdir -p /home/qch/wheels-tf-gpu
  if [[ -f "$TF_DONE" && -x /home/qch/venv-tf-gpu/bin/python ]]; then
    echo "TF GPU 已装好（done 存在）"
  elif [[ -f /home/qch/wheels-tf-gpu/install.pid ]] && kill -0 "$(cat /home/qch/wheels-tf-gpu/install.pid)" 2>/dev/null; then
    echo "TF GPU 安装正在跑 pid=$(cat /home/qch/wheels-tf-gpu/install.pid)"
  else
    echo "启动后台 TF GPU 安装（tee 到 $TF_LOG）"
    nohup bash -c 'bash "$0" 2>&1 | tee "$1"; echo "EXIT=$?" >> "$1"' "$DIR/scripts/install_tf_gpu.sh" "$TF_LOG" >/dev/null 2>&1 &
    echo $! > /home/qch/wheels-tf-gpu/install.pid
    echo "pid=$(cat /home/qch/wheels-tf-gpu/install.pid)"
  fi
  echo

  echo "===== 3. Qwen maxbs 续跑（后台，日志 /home/qch/qwen_maxbs/run.log）====="
  QLOG=/home/qch/qwen_maxbs/run.log
  mkdir -p /home/qch/qwen_maxbs
  if [[ -f /home/qch/qwen_maxbs/done ]]; then
    echo "qwen maxbs 已完成: $(cat /home/qch/qwen_maxbs/done)"
  elif [[ -f /home/qch/qwen_maxbs/run.pid ]] && kill -0 "$(cat /home/qch/qwen_maxbs/run.pid)" 2>/dev/null; then
    echo "qwen maxbs 正在跑 pid=$(cat /home/qch/qwen_maxbs/run.pid)"
  else
    rm -f /home/qch/qwen_maxbs/done
    nohup env PORT=8848 bash "$DIR/scripts/qwen_maxbs_128.sh" > "$QLOG" 2>&1 &
    echo $! > /home/qch/qwen_maxbs/run.pid
    echo "started pid=$(cat /home/qch/qwen_maxbs/run.pid)"
  fi
  sleep 8
  echo "-- TF 安装日志尾 --"
  tail -5 "$TF_LOG" 2>/dev/null || echo "(无)"
  echo "-- qwen 日志尾 --"
  tail -5 "$QLOG" 2>/dev/null || echo "(无)"
  echo
  echo "### 完成：状态检查 + 两个后台任务已起"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
