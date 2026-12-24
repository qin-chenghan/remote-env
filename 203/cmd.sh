#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入**（启动旧 dockerd + corex5-py311 容器，不改其内文件）。
#       然后只读：容器内 venv / vllm baseline 哈希 / 编译工具 / Python headers / r14 条件。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

D="docker"
DOLD="docker -H unix:///var/run/docker-old.sock"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：启动旧 dockerd + corex5-py311；只读检查容器内环境"
  echo

  echo "===== 1. 启动旧 dockerd（若未运行） ====="
  [ -f /tmp/docker-old-daemon.json ] || echo '{"data-root": "/home/docker"}' > /tmp/docker-old-daemon.json
  if $DOLD info >/dev/null 2>&1; then
    echo "旧 dockerd 已在运行"
  else
    nohup dockerd --config-file=/tmp/docker-old-daemon.json \
      -H unix:///var/run/docker-old.sock \
      --pidfile=/var/run/docker-old.pid \
      --exec-root=/tmp/docker-old-exec \
      --iptables=false --ip-forward=false --bridge=none \
      >/tmp/dockerd-old.log 2>&1 &
    sleep 6
    echo "已启动旧 dockerd"
  fi
  $DOLD info 2>/dev/null | grep -E "Docker Root Dir|Containers:|Running:" | head -3

  echo
  echo "===== 2. 启动 corex5-py311 ====="
  $DOLD inspect -f '{{.State.Status}}' corex5-py311 2>&1 | head -1
  $DOLD start corex5-py311 2>&1 | head -2 || true
  sleep 5
  $DOLD ps --format '{{.Names}}\t{{.Status}}' 2>/dev/null | head -5

  echo
  echo "===== 3. 容器内 venv / vllm / 工具 ====="
  $DOLD exec corex5-py311 bash -lc '
    echo "-- venv --"
    ls -d /opt/corex311 /opt/python-3.11.6 2>/dev/null
    /opt/corex311/bin/python -V 2>&1 | head -1
    cat /opt/corex311/pyvenv.cfg 2>/dev/null
    echo "-- r14 baseline 哈希 --"
    SP=/opt/corex311/lib/python3.11/site-packages
    for f in vllm/envs.py vllm/v1/worker/gpu_model_runner.py vllm/v1/attention/backends/ilu_flash_attn.py vllm/config/compilation.py vllm/model_executor/layers/logits_processor.py; do
      [ -f "$SP/$f" ] && echo "$(sha256sum "$SP/$f" | cut -d" " -f1)  $f" || echo "MISS  $f"
    done
    echo "-- 已装组件 --"
    ls $SP | grep -iE "host_opt|torch_module_attr|hugetext|prefill_fuse|qkkv" | head
    echo "-- vllm/torch 版本 --"
    /opt/corex311/bin/python -c "import vllm, torch; print(\"vllm\", vllm.__version__, \"torch\", torch.__version__)" 2>&1 | tail -1
    echo "-- 编译工具 --"
    for c in gcc g++ cmake make ninja unzip git curl; do printf "%-8s " $c; command -v $c || echo MISS; done
    gcc -dumpfullversion 2>/dev/null; gcc -dumpmachine 2>/dev/null
    ls /usr/lib/gcc/x86_64-linux-gnu/*/include/gcov.h 2>/dev/null | head -2
    which gcc-ar gcc-ranlib gcov-tool 2>/dev/null
    ls /opt/python-3.11.6/include/python3.11/Python.h /opt/corex311/include/python3.11/Python.h 2>&1 | head -3
    nproc
    echo "-- GPU --"
    ls /dev/iluvatar* 2>/dev/null | head -4
    /opt/corex311/bin/python -c "import torch; print(\"cuda avail:\", torch.cuda.is_available(), torch.cuda.device_count())" 2>&1 | tail -1
  ' 2>&1 | head -50

  echo
  echo "===== 4. 容器挂载 / 磁盘 ====="
  $DOLD inspect corex5-py311 --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}' 2>/dev/null | head -10
  df -h / /home /tmp /data-hdd /data-ssd 2>/dev/null | head -8

  echo
  echo "### 完成：旧 dockerd + corex5-py311 启动与环境检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
