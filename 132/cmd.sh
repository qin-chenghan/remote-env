#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：只读。cpu_moe 容器已于 12-25 14:19 退出；卡从 5 张变 4 张（davinci0..3，NPU2 空闲）。
#   查宿主是否有 Python 3.11 + numpy 可直接跑 CPU-only bench（_kernels 是 cpython-311 扩展），
#   以及容器内旧 python 路径是否可直接调用；不动容器、不动卡。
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
  echo "### script: 132 只读：确认宿主能否直接跑 CPU-only bench（cpython-311 + numpy）"
  echo

  echo "== 1. 候选 python 解释器 =="
  for py in python3 /usr/bin/python3 /usr/local/python3.11.10/bin/python3 /home/l30071344/Anaconda/bin/python3; do
    if [[ -x "$py" ]] || command -v "$py" >/dev/null 2>&1; then
      echo "-- $py: $($py -V 2>&1) numpy=$($py -c 'import numpy; print(numpy.__version__)' 2>&1 | head -1)"
    else
      echo "-- $py: (missing)"
    fi
  done

  echo
  echo "== 2. 宿主 python3 搜索 cpython-311 =="
  ls -d /usr/local/python3.11.10 2>&1 | head -2
  ls /usr/local/python3.11.10/bin/python3* 2>&1 | head -5
  command -v python3.11 2>&1 | head -2

  echo
  echo "== 3. _kernels 能否被候选 python 加载（不初始化 NPU） =="
  for py in /usr/local/python3.11.10/bin/python3 python3 /usr/bin/python3; do
    if command -v "$py" >/dev/null 2>&1 || [[ -x "$py" ]]; then
      echo "-- $py:"
      PYTHONPATH=/home/qch/moe-offload/work_cpu_only/package timeout 30 "$py" -c "import cpu_moe_compute._kernels as k; print('import ok', k)" 2>&1 | tail -2
    fi
  done

  echo
  echo "== 4. 模型与脚本还在？ =="
  ls -d /data/weights/DeepSeek-V4.1-Flash-1017 2>&1 | head -1
  ls -la /home/qch/moe-offload/*.py /home/qch/moe-offload/*.sh 2>&1 | head -10

  echo
  echo "== 5. docker start 预检（只读，不启动）：容器设备映射 =="
  timeout 30 docker inspect -f '{{range .HostConfig.Devices}}{{.PathOnHost}} {{end}}' cpu_moe 2>&1 | head -3
  timeout 30 docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' cpu_moe 2>&1 | grep -E "ASCEND|PYTHONPATH|LD_LIBRARY" | head -10

  echo
  echo "### 完成：宿主 CPU-only bench 可行性确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
