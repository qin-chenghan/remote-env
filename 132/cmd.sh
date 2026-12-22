#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：重新 clone 两个 fork 仓到 /home/qch/moe-offload（上轮外层 timeout 20s 太短被中断）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 重新 clone 两个 fork 仓到 $WORK（超时 900s）"
  echo

  echo "== 1. 清理上轮中断的半成品 =="
  ls -la "$WORK" 2>&1 | head -10
  for d in vllm-ascend cpu_moe_compute; do
    if [ -d "$WORK/$d" ] && ! git -C "$WORK/$d" rev-parse HEAD >/dev/null 2>&1; then
      echo "删除半成品 $WORK/$d"
      rm -rf "$WORK/$d"
    fi
  done

  echo
  echo "== 2. clone（容器 cpu_moe 内执行，写入 /home/qch） =="
  timeout 900 docker exec cpu_moe bash -lc "
    set -e
    mkdir -p $WORK
    cd $WORK
    if [ -d vllm-ascend/.git ]; then
      echo '(vllm-ascend 已存在，跳过 clone)'
    else
      git clone -b cpu-moe-upstream-review https://github.com/qin-chenghan/vllm-ascend.git vllm-ascend 2>&1 | tail -3
    fi
    if [ -d cpu_moe_compute/.git ]; then
      echo '(cpu_moe_compute 已存在，跳过 clone)'
    else
      git clone https://github.com/qin-chenghan/cpu_moe_compute.git cpu_moe_compute 2>&1 | tail -3
    fi
    for d in vllm-ascend cpu_moe_compute; do
      if [ -d \$d/.git ]; then
        git -C \$d remote add upstream https://github.com/yxk-fdu/\$d.git 2>/dev/null || true
        echo \"-- \$d --\"
        git -C \$d log --oneline -1
        git -C \$d branch --show-current
        git -C \$d remote -v | head -4
      fi
    done
    git -C vllm-ascend remote set-branches origin cpu-moe-upstream-review 2>/dev/null || true
    git -C vllm-ascend remote set-branches upstream cpu-moe-upstream-review 2>/dev/null || true
    git -C cpu_moe_compute remote set-branches origin main 2>/dev/null || true
    git -C cpu_moe_compute remote set-branches upstream main 2>/dev/null || true
  " 2>&1 | tail -40

  echo
  echo "== 3. 确认结果（宿主视角） =="
  ls -la "$WORK" 2>&1 | head -10
  for d in vllm-ascend cpu_moe_compute; do
    if [ -d "$WORK/$d/.git" ]; then
      echo "-- $d --"
      git -C "$WORK/$d" log --oneline -1 2>&1
      git -C "$WORK/$d" branch --show-current 2>&1
      du -sh "$WORK/$d" 2>&1
    fi
  done

  echo
  echo "### 完成：clone 两个 fork 仓"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
