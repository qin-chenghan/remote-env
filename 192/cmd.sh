#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。TP2 timeline 采集前置检查（GPU/端口/磁盘/ixsys/插件/频率）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：TP2 timeline 前置检查"

  echo
  echo "===== 1. GPU / 端口 / 进程 ====="
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 空闲"
  docker exec corex5-py311 bash -lc "pgrep -af 'vllmBench|api_server|ixsys' | grep -v pgrep | head -4" || echo "无进程"

  echo
  echo "===== 2. 频率 / boost ====="
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  for c in 64 96 127; do echo "cpu$c max=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq 2>/dev/null) cur=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq 2>/dev/null)"; done

  echo
  echo "===== 3. 磁盘 ====="
  df -h /home | tail -1
  du -sh /home/qch/scripts/litehost_perf/vllmBench-tp2 2>/dev/null
  du -sh /home/qch/scripts/litehost_perf/vllmBench-final 2>/dev/null

  echo
  echo "===== 4. 容器内工具 / 插件路径 ====="
  docker exec corex5-py311 bash -lc 'ls -la /usr/local/corex/bin/ixsys /usr/local/corex/bin/ixsmi 2>&1 | head -4
    for p in /opt/corex311/bin/python3 /opt/corex311-cpython-vllm/bin/python3 /home/qch/plugins/prefill_fuse /home/qch/plugins/qkkv /home/qch/plugins/hugetext/runtime /home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6 /home/qch/plugins/ext_build /home/qch/scripts/litehost_perf/procutil.py; do [ -e "$p" ] && echo "OK   $p" || echo "MISS $p"; done'

  echo
  echo "===== 5. 已有 TP4 timeline 脚本（模板参考） ====="
  ls -la /home/qch/scripts/litehost_perf/vllmBench_lite_final_*torch*.sh /home/qch/scripts/litehost_perf/vllmBench_lite_final_*ixsys*.sh 2>&1 | head -8
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
