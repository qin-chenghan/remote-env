#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。找 libcudart / cuda_runtime_api.h（宿主+容器）、查残留进程、看容器里编译器。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：找 corex runtime/头文件 + 残留进程"

  echo
  echo "===== 1. 宿主 /usr/local/corex* 结构 ====="
  ls -la /usr/local/ | grep -i corex
  find /usr/local/corex -maxdepth 3 2>/dev/null | head -30
  find / -xdev -name 'libcudart.so*' 2>/dev/null | head -10
  find / -xdev -name 'cuda_runtime_api.h' 2>/dev/null | head -10

  echo
  echo "===== 2. 容器内 corex 结构 ====="
  docker exec corex5-py311 bash -lc 'ls -la /usr/local/ | grep -i corex; find /usr/local/corex* -maxdepth 2 2>/dev/null | head -20; find /usr/local -name "libcudart.so*" 2>/dev/null | head -5; find /usr/local -name "cuda_runtime_api.h" 2>/dev/null | head -5; which gcc g++ cc c++ make 2>&1; gcc --version 2>&1 | head -1' 2>&1 | head -40

  echo
  echo "===== 3. 残留进程 ====="
  echo "--- 宿主 ---"
  pgrep -af 'tp2_chain_run|vllmBench_lite_final|api_server|docker exec' | grep -v pgrep | head -10 || echo "(无)"
  echo "--- 容器 ---"
  docker exec corex5-py311 bash -lc "pgrep -af 'tp2_chain_run|vllmBench_lite_final|api_server' | grep -v pgrep" | head -10 || echo "(无)"
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 未监听"
  echo "--- 容器列表 ---"
  docker ps --format '{{.Names}} {{.Status}}' 2>/dev/null | head -5

  echo
  echo "===== 4. 容器里能否用 corex python 跑 build_corex（看 python3 路径） ====="
  docker exec corex5-py311 bash -lc 'which python3; python3 --version; ls /opt/corex311/bin/python3' 2>&1 | head -5
  echo "--- 宿主 /tmp/corexroot ---"
  ls -la /tmp/corexroot/lib64/ 2>/dev/null
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
