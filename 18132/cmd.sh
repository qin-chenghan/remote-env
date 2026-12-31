#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**写入（只用 /home/qch）**。补测 Qwen 2048/2048 maxbs（预估 87）+ 吞吐扫描。
#   同时加一条只读评估：18132 上 NGC tensorflow arm64 镜像可行性（docker 版本、宿主 libcuda、能否 pull）。
#   setsid 后台 + 监控到结束（60s 一行，ALL_DONE 即退）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

LOGDIR=/home/qch/run_2048
DONE=$LOGDIR/ALL_DONE

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：Qwen 2048/2048 maxbs + 吞吐 + NGC TF 镜像评估（只读）"
  echo

  echo "===== 0. 现状 ====="
  nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader | head -2
  pgrep -af 'vllm.entrypoints|qwen_|throughput' | grep -v pgrep | head -4 || echo "(无残留)"
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs|qwen_throughput_sweep|qwen_maxbs_2048' 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  sleep 2
  for p in $(pgrep -f 'vllm.entrypoints|qwen_maxbs|qwen_throughput_sweep' 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  echo "残留: $(pgrep -af 'vllm.entrypoints|qwen_' | grep -v pgrep | head -2 || echo 无)"
  echo

  echo "===== 1. NGC TF arm64 镜像评估（只读）====="
  docker version --format '{{.Server.Version}}' 2>&1 | head -2
  echo "宿主 libcuda 位置:"
  ls -la /usr/lib64/libcuda.so* /usr/lib/aarch64-linux-gnu/libcuda.so* /usr/local/cuda/lib64/libcuda.so* 2>/dev/null | head -8
  ldconfig -p 2>/dev/null | grep -i 'libcuda\.so' | head -3
  echo "宿主 nvidia 设备: $(ls /dev/nvidia* 2>/dev/null | tr '\n' ' ')"
  echo "docker 是否配置 nvidia runtime: $(docker info 2>/dev/null | grep -i 'Runtimes' | head -1)"
  echo "nvidia-container-toolkit: $(command -v nvidia-container-toolkit || echo 无) / $(command -v nvidia-container-runtime || echo 无)"
  echo "-- 尝试 docker manifest inspect（不走 pull，只读）--"
  timeout 30 docker manifest inspect nvcr.io/nvidia/tensorflow:25.02-tf2-py3 2>&1 | head -10 || echo "(manifest inspect 失败/不支持)"
  echo "-- 网络：能否访问 nvcr.io（经代理）--"
  ( source /home/qch/env/set_proxy.sh >/dev/null 2>&1 || true
    timeout 10 curl -sIL -o /dev/null -w 'nvcr %{http_code}\n' https://nvcr.io/v2/ 2>&1 | tail -1 )
  echo

  echo "===== 2. setsid 后台启动 2048/2048 ====="
  mkdir -p "$LOGDIR"
  rm -f "$DONE"
  setsid nohup bash "$DIR/scripts/qwen_maxbs_2048.sh" > "$LOGDIR/run.log" 2>&1 < /dev/null &
  echo $! > "$LOGDIR/run.pid"
  disown 2>/dev/null || true
  echo "started pid=$(cat "$LOGDIR/run.pid")"
  sleep 10
  tail -5 "$LOGDIR/run.log"
  echo

  echo "===== 3. 监控（60s 一行，结束即退）====="
  start=$(date +%s)
  while :; do
    now=$(date +%s); el=$((now - start))
    p=$(pgrep -f 'qwen_maxbs_2048|qwen_maxbs_128|qwen_throughput_sweep|vllm.entrypoints' | head -1)
    phase=$(grep -aE '^=====|^##########|^### |^=== ' "$LOGDIR/run.log" 2>/dev/null | tail -1 | cut -c1-100)
    echo "[$(date -u +%H:%M:%SZ) +${el}s] proc=${p:-no} | ${phase:-（无阶段）}"
    [[ -f "$DONE" ]] && { echo "ALL_DONE"; break; }
    if [[ -z "$p" ]]; then echo "!! 进程不在（可能结束）"; break; fi
    [[ $el -ge 7200 ]] && { echo "!! MAX_WAIT"; break; }
    sleep 60
  done
  echo
  echo "===== run.log 尾 60 行 ====="
  tail -60 "$LOGDIR/run.log" 2>/dev/null
  echo
  echo "===== 2048 sweep csv ====="
  cat /home/qch/qwen_throughput/in2048_out2048/sweep.csv 2>/dev/null
  echo "### 完成：2048/2048 + NGC 评估"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
