#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。验证 235 opt 前置：r14 baseline 哈希、THP、编译工具、hugetext 源码、已装组件。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
Z=/home/z00992651
VENV=$Z/opt/corex311

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 opt 前置验证"
  echo

  echo "===== 1. r14 baseline 哈希（5 个文件） ====="
  SP=$VENV/lib/python3.11/site-packages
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

  echo
  echo "===== 2. THP / 大页 ====="
  echo "enabled=$(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null)"
  echo "defrag=$(cat /sys/kernel/mm/transparent_hugepage/defrag 2>/dev/null)"
  echo "hpage_pmd_size=$(cat /sys/kernel/mm/transparent_hugepage/hpage_pmd_size 2>/dev/null)"
  echo "HugePages_Total=$(grep HugePages_Total /proc/meminfo 2>/dev/null)"
  echo "AnonHugePages=$(grep AnonHugePages /proc/meminfo 2>/dev/null)"

  echo
  echo "===== 3. 编译工具（容器内） ====="
  docker exec corex5-v0.23.0 bash -lc '
    for c in gcc g++ cmake make ninja git curl; do printf "%-8s " $c; command -v $c || echo MISS; done
    gcc --version 2>/dev/null | head -1
    echo "-- python headers (3.11 venv) --"
    ls /home/z00992651/opt/corex311/include/python3.11/Python.h 2>&1
    ls /home/z00992651/opt/python-3.11.6/include/python3.11/Python.h 2>&1
  ' 2>&1 | head -30

  echo
  echo "===== 4. hugetext / mimalloc 源码（全盘） ====="
  find /home /data /opt /usr/local -maxdepth 5 \( -iname "*hugetext*" -o -iname "*mimalloc*" \) 2>/dev/null | grep -vE "vllmBench|hugetext_report" | head -20
  echo "-- /home 其他用户 --"
  ls -la /home/w00937119 /home/z30059427 2>/dev/null | head -10

  echo
  echo "===== 5. 已装组件检查（venv） ====="
  ls $SP | grep -iE "host_opt|torch_module_attr|hugetext|prefill_fuse|qkkv" | head
  echo "-- .host-opt-pr-backup --"
  ls -la $SP/.host-opt-pr-backup 2>/dev/null | head -5 || echo "无"
  echo "-- python3.11 venv 结构 --"
  cat $VENV/pyvenv.cfg 2>/dev/null
  echo "-- PGO 特征 --"
  ls -la $VENV/bin/python3 $VENV/bin/python 2>/dev/null
  $VENV/bin/python -c "import sys; print(sys.version); print(sys.executable)" 2>&1 | head -3

  echo
  echo "===== 6. 代理与网络 ====="
  ls -la /home/qch/env 2>/dev/null
  cat /home/qch/env/set_proxy.sh 2>/dev/null | head -10
  echo "-- z00992651 env --"
  ls -la $Z/env 2>/dev/null | head -10

  echo
  echo "===== 7. vllmBench_lite.sh 中 PREFIX 与 opt 相关默认 ====="
  grep -n "PREFIX\|PYTHON_BIN\|HOST_TOOLKIT\|CPU_RANGE\|HOST_PATH\|MIMALLOC\|PLUGIN\|HUGE\|TORCH_MODULE\|COMPILATION\|LD_PRELOAD" $Z/litehost_perf/vllmBench_lite.sh | head -40

  echo
  echo "### 完成：235 opt 前置验证"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
