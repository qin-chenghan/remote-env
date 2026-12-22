#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：检查 /home/qch 与 git 条件；把 qin-chenghan fork 的两个仓 clone 到
#       /home/qch/moe-offload/ 下（vllm-ascend@cpu-moe-upstream-review、cpu_moe_compute@main）。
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
  echo "### script: 132 检查 /home/qch 并把两个 fork 仓 clone 到 $WORK"
  echo

  echo "== 1. /home/qch 现状（宿主） =="
  ls -la /home/qch 2>&1 | head -20
  echo "-- $WORK --"
  ls -la "$WORK" 2>&1 | head -20 || echo "(不存在)"

  echo
  echo "== 2. git / 网络条件 =="
  git --version 2>&1
  echo "-- container 内 git --"
  timeout 10 docker exec cpu_moe bash -lc 'git --version 2>&1; env | grep -i proxy | head -5; timeout 8 git ls-remote https://github.com/qin-chenghan/cpu_moe_compute.git HEAD 2>&1 | head -2' 2>&1 | head -20

  echo
  echo "== 3. clone 两个 fork 仓到 $WORK（容器 cpu_moe 内执行，写入 /home/qch） =="
  timeout 20 docker exec cpu_moe bash -lc "
    set -e
    mkdir -p $WORK
    cd $WORK
    if [ -d vllm-ascend/.git ]; then
      echo '(vllm-ascend 已存在，跳过 clone)'
    else
      timeout 180 git clone -b cpu-moe-upstream-review https://github.com/qin-chenghan/vllm-ascend.git vllm-ascend 2>&1 | tail -3
    fi
    if [ -d cpu_moe_compute/.git ]; then
      echo '(cpu_moe_compute 已存在，跳过 clone)'
    else
      timeout 120 git clone https://github.com/qin-chenghan/cpu_moe_compute.git cpu_moe_compute 2>&1 | tail -3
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
  " 2>&1 | tail -30

  echo
  echo "== 4. 确认结果（宿主视角 /home/qch/moe-offload） =="
  ls -la "$WORK" 2>&1 | head -10
  for d in vllm-ascend cpu_moe_compute; do
    if [ -d "$WORK/$d/.git" ]; then
      echo "-- $d --"
      git -C "$WORK/$d" log --oneline -1 2>&1
      git -C "$WORK/$d" branch --show-current 2>&1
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
