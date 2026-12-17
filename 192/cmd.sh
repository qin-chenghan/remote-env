#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：只读。确认 192 上 ixsys / torch profiler 采集前置（ixsys 路径、容器内可见性、磁盘、GPU 空闲、脚本目录）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 torch profiler / ixsys 脚本前置检查"

  echo
  echo "===== 1. 宿主 ixsys ====="
  ls -la /usr/local/corex/bin/ixsys /usr/local/corex-5.0.0/bin/ixsys 2>&1
  command -v ixsys; which ixsys 2>/dev/null
  echo "--- LD_LIBRARY_PATH ---"
  echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-}"
  echo "--- profile.d ---"
  cat /etc/profile.d/corex.sh 2>/dev/null
  echo "--- ixsys --help (前30行) ---"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:/usr/local/corex/lib64 /usr/local/corex/bin/ixsys --help 2>&1 | head -30

  echo
  echo "===== 2. 容器内 ixsys / 工具 ====="
  docker exec corex5-py311 bash -lc 'ls -la /usr/local/corex/bin/ixsys /usr/local/corex-5.0.0/bin/ixsys 2>&1; echo ---; which ixsys; echo ---; ls /usr/local/corex/bin/ | head -30; echo ---; echo LD=$LD_LIBRARY_PATH' 2>&1 | head -40
  echo "--- 容器内 pytorch_profiler / torch version ---"
  docker exec corex5-py311 bash -lc 'env -u PYTHONPATH -u PYTHONHOME /opt/corex311/bin/python -c "import torch; print(torch.__version__)"' 2>&1

  echo
  echo "===== 3. 脚本与工具目录 ====="
  ls -la /home/qch/scripts/litehost_perf/ | head -40
  echo "--- litehost_perf/vllmBench dirs ---"
  ls -la /home/qch/scripts/litehost_perf/vllmBench/ 2>/dev/null | tail -10

  echo
  echo "===== 4. 运行环境（GPU/磁盘/进程） ====="
  echo "--- nvidia-smi-free: ixsmi ---"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi 2>&1 | head -20
  echo "--- df ---"
  df -h / /home /home/qch /home/models 2>/dev/null
  echo "--- vllm 进程（8848） ---"
  pgrep -af 'vllm|api_server' | head -5
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
  echo "--- docker ps ---"
  docker ps --format '{{.Names}} {{.Status}}' | head -10
  echo "--- 容器内 /home 挂载 ---"
  docker exec corex5-py311 bash -lc 'ls -d /home/qch/scripts/litehost_perf && ls /opt/corex311/bin/python /opt/corex311-cpython-vllm/bin/python 2>&1' 2>&1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
