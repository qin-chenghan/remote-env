#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。纯 Python 微基准（与 32 同脚本），比较 32/192 每周期效率。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：纯Python微基准（32 vs 192）"

  echo
  echo "===== 1. 环境 ====="
  uptime
  docker ps --format '{{.Names}} {{.Status}}' 2>&1 | head -3 || echo "docker 不可用"
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  echo "cpu64 cur=$(cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_cur_freq 2>/dev/null) max=$(cat /sys/devices/system/cpu/cpu64/cpufreq/scaling_max_freq 2>/dev/null)"

  echo
  echo "===== 2. 部署微基准脚本 + 运行 ====="
  cp -f "$DIR/micro.py" /home/qch/micro_bench_qch.py && echo "deployed micro_bench_qch.py"
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -q corex5-py311; then
    echo "--- 容器 base venv ---"
    docker exec corex5-py311 bash -lc 'env -u PYTHONPATH /opt/corex311/bin/python3 /home/qch/micro_bench_qch.py 2>&1 || true'
    echo "--- 容器 PGO venv ---"
    docker exec corex5-py311 bash -lc 'env -u PYTHONPATH /opt/corex311-cpython-vllm/bin/python3 /home/qch/micro_bench_qch.py 2>&1 || true'
  else
    echo "容器 corex5-py311 未运行，试宿主 python3"
    python3 /home/qch/micro_bench_qch.py 2>&1 || echo "宿主 python3 不可用"
  fi
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
