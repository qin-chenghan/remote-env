#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。203 opt 部署前置探测：容器/venv/磁盘/vllm baseline/源码/工具/代理/THP/网络。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-py311
VENV=/opt/corex311
SP=$VENV/lib/python3.11/site-packages

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### arch:   $(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：203 opt 部署前置探测"
  echo

  echo "===== 1. 系统 / CPU / GPU ====="
  cat /etc/os-release 2>/dev/null | head -3
  uname -r
  lscpu | grep -E "Model name|Socket|Core|Thread|NUMA|CPU\(s\):" | head -8
  echo "boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
  echo "-- GPU --"
  ixsmi 2>/dev/null | grep -E "MiB /|GPU " | head -12
  ls /dev/iluvatar* 2>/dev/null
  cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo "no itr_multi_compute_engine"

  echo
  echo "===== 2. 磁盘 / 内存 ====="
  df -h / /home /tmp /data-hdd /data-ssd 2>/dev/null | head -10
  free -g | head -2
  mount | grep -E " /tmp | /data-hdd | /data-ssd " | head -5

  echo
  echo "===== 3. 容器与 venv ====="
  docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>/dev/null | head -10
  echo "-- venv --"
  ls -d /opt/corex311 /opt/python-3.11* /opt/cpython-vllm* 2>/dev/null
  ls $VENV/bin/python* 2>/dev/null
  $VENV/bin/python -V 2>&1 | head -1
  echo "-- pyvenv.cfg --"
  cat $VENV/pyvenv.cfg 2>/dev/null

  echo
  echo "===== 4. vllm 版本与 r14 baseline 哈希 ====="
  for f in vllm/envs.py vllm/v1/worker/gpu_model_runner.py vllm/v1/attention/backends/ilu_flash_attn.py vllm/config/compilation.py vllm/model_executor/layers/logits_processor.py; do
    if [ -f "$SP/$f" ]; then echo "$(sha256sum "$SP/$f" | cut -d' ' -f1)  $f"; else echo "MISS  $f"; fi
  done
  echo "-- 期望（r14 MANIFEST baseline）--"
  cat <<'X'
24e2e0aff019ca4a1f05517dfdba3764139fb775896e22904114715b258323bb  vllm/envs.py
ff9f2df42976347b85fbd6e12623b217e1beda6d5248a5662b3cf397eacaef59  vllm/v1/worker/gpu_model_runner.py
469e7198cfeb81135a7e043fa7ad885d8433571c7a629f30bd3057eff16e36cd  vllm/v1/attention/backends/ilu_flash_attn.py
608629bb70d6f66f7250c31e3af4333e9a10c86f7c3ef5b84527d4166b44b4d3  vllm/config/compilation.py
d6dfec7287020d587f4a4d475ce113c383b2eb55afe5ae9b0e037df2e2d13310  vllm/model_executor/layers/logits_processor.py
X
  echo "-- 已装组件 --"
  ls $SP 2>/dev/null | grep -iE "host_opt|torch_module_attr|hugetext|prefill_fuse|qkkv" | head

  echo
  echo "===== 5. CPython 源码 / 工具 / 代理 / THP ====="
  ls -la /opt/Python-3.11* /home/qch/*Python* /tmp/Python-3.11* 2>/dev/null | head -5
  find / -maxdepth 4 -name "Python-3.11*.tar.xz" 2>/dev/null | head -5
  echo "-- 容器内编译工具 --"
  docker exec $CT bash -lc '
    for c in gcc g++ cmake make ninja unzip git curl; do printf "%-8s " $c; command -v $c || echo MISS; done
    gcc -dumpfullversion 2>/dev/null; gcc -dumpmachine 2>/dev/null
    ls /usr/lib/gcc/x86_64-linux-gnu/*/include/gcov.h 2>/dev/null | head -2
    which gcc-ar gcc-ranlib gcov-tool 2>/dev/null
    ls /opt/python-3.11.6/include/python3.11/Python.h /opt/corex311/include/python3.11/Python.h 2>&1 | head -3
    nproc
  ' 2>&1 | head -20
  echo "-- 代理 --"
  ls -la /home/qch/env 2>/dev/null; cat /home/qch/env/set_proxy.sh 2>/dev/null | head -8
  echo "THP enabled=$(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null)"
  echo "hpage_pmd_size=$(cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size 2>/dev/null)"

  echo
  echo "===== 6. /home/qch 与已有数据 ====="
  ls -la /home/qch 2>/dev/null | head -20
  echo "-- litehost_perf 脚本 --"
  ls -la /home/qch/scripts/litehost_perf/vllmBench_lite*.sh 2>/dev/null | head -10
  echo "-- vllmBench 结果 --"
  ls -la /home/qch/scripts/litehost_perf/vllmBench/ 2>/dev/null | head -10
  echo "-- transfer --"
  ls -la /home/qch/transfer 2>/dev/null | head -20

  echo
  echo "### 完成：203 opt 前置探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
