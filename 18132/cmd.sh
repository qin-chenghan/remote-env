#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。18132 三模型（Qwen3-0.6B / BERT / din_mmoe）部署摸底：
#   系统 Python/python 包、docker 镜像与容器、磁盘、/home 布局、模型目录是否已存在、
#   走代理的 PyPI / ModelScope 可达性、GPU 可见性（容器内）。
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
  echo "### 只读：三模型部署前置摸底"
  echo

  echo "===== 1. 系统 / Python ====="
  uname -m; cat /etc/os-release | grep -E '^PRETTY_NAME'
  echo "-- python --"
  for p in python3 python3.11 python3.12 python3.13; do
    command -v $p >/dev/null && echo "$p: $(command -v $p) -> $($p --version 2>&1)"
  done
  echo "-- 系统 python3 关键包 --"
  python3 -m pip list 2>/dev/null | grep -iE '^(torch|transformers|vllm|tensorflow|numpy|optimum-benchmark|datasets) ' | head -10 || echo "(pip list 失败或无)"
  echo "-- 已有 venv / 环境目录 --"
  ls -d /opt/* /home/qch/* 2>/dev/null | head -30
  echo

  echo "===== 2. Docker / 镜像 / 容器 ====="
  docker version --format '{{.Server.Version}}' 2>&1 | head -2
  echo "-- 镜像 --"
  timeout 20 docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' 2>&1 | head -20
  echo "-- 容器 --"
  timeout 20 docker ps -a --format '{{.Names}} {{.Image}} {{.Status}}' 2>&1 | head -20
  echo "-- docker 数据目录 --"
  df -h /var/lib/docker 2>/dev/null | tail -1
  echo

  echo "===== 3. 磁盘 / home ====="
  df -h / /home 2>/dev/null | tail -3
  echo "-- /home 顶层 --"
  ls -la /home/ 2>/dev/null | head -20
  echo "-- 模型目录探测 --"
  for d in /home/model /home/model/ts /home/models /home/qch/models; do
    echo "$d: $(ls -d $d 2>/dev/null || echo 无)"
    ls $d 2>/dev/null | head -10
  done
  echo "-- 已知模型路径 --"
  for m in /home/model/ts/Qwen3-0.6B /home/model/ts/bert-base-uncased /home/model/ts/din_mmoe /home/models/Qwen3-0.6B /home/models/bert-base-uncased /home/models/din_mmoe /home/qch/models/Qwen3-0.6B /home/qch/models/bert-base-uncased /home/qch/models/din_mmoe; do
    [[ -d "$m" ]] && echo "EXISTS $m ($(du -sh $m 2>/dev/null | cut -f1))" || true
  done
  echo

  echo "===== 4. 代理下 PyPI / ModelScope / GitCode 可达性 ====="
  # shellcheck disable=SC1091
  source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
  for u in \
    "https://pypi.org/simple/vllm/" \
    "https://mirrors.aliyun.com/pypi/simple/vllm/" \
    "https://modelscope.cn/api/v1/models/Qwen/Qwen3-0.6B" \
    "https://gitcode.com/codesheepchen/din_mmoe" ; do
    code=$(curl -sL --max-time 15 -o /dev/null -w '%{http_code}' "$u" 2>&1)
    echo "$code  $u"
  done
  echo "-- 代理下 pip 配置 --"
  cat /etc/pip.conf ~/.pip/pip.conf ~/.config/pip/pip.conf 2>/dev/null | head -10
  echo "-- 用户提供的 /home/qch 内容 --"
  ls -la /home/qch/ 2>/dev/null | head -20
  echo

  echo "===== 5. GPU 可见性 ====="
  nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader 2>&1 | head -3
  echo "-- 容器内试跑（如果无容器则跳过）--"
  echo "-- /dev/nvidia* --"
  ls /dev/nvidia* 2>&1 | head -5
  echo

  echo "===== 6. 本地是否有现成 vllm/torch 容器镜像 ====="
  timeout 20 docker images 2>/dev/null | grep -iE 'corex|vllm|torch|tf|tensorflow' | head -10 || echo "(无或 docker 慢)"
  echo

  echo "### 完成：18132 三模型部署前置"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
