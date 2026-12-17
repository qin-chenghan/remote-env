#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。确认 torch_fastpath 与 mimalloc 在服务/worker 里已生效（查 /proc/pid/maps + 进程环境 + module attr）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
R=$(ls -dt /home/qch/scripts/litehost_perf/vllmBench/opt-smoke_* | head -1)

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：确认 torch_fastpath / mimalloc 生效"

  echo
  echo "===== 1. server.log 里找 fastpath / mimalloc 相关 ====="
  grep -aiE 'fastpath|torch_module_attr|slot_native|mimalloc|MALLOCSTATS|attr' "$R/logs/server.log" 2>/dev/null | head -8
  echo "(空=日志没打印，需另法确认)"

  echo
  echo "===== 2. 用 venv 直接复现两个环境的启动：确认会加载 ====="
  docker exec "$CT" bash -lc '
    cd /tmp
    echo "-- torch_fastpath (slot_native) --"
    env -u PYTHONPATH -u PYTHONHOME TORCH_MODULE_ATTR_FASTPATH=slot_native \
      /opt/corex311-cpython-vllm/bin/python -c "
import torch
import torch_module_attr_fastpath as t
print(t.status())
" 2>&1 | tail -3
    echo "-- mimalloc LD_PRELOAD --"
    env -u PYTHONPATH -u PYTHONHOME \
      LD_PRELOAD=/home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6 \
      /opt/corex311-cpython-vllm/bin/python -c "
import os
maps=open(\"/proc/self/maps\").read()
print(\"mimalloc_in_maps:\", \"mimalloc\" in maps)
" 2>&1 | tail -3
  '

  echo
  echo "===== 3. 对 opt 冒烟那次服务的 server.process.json/日志：确认环境变量确实传了 ====="
  cat "$R/server.process.json" 2>/dev/null | head -c 400; echo
  echo "-- 是否有记录的 env（有的 procutil exec 会记）--"
  ls "$R"/logs/ | head; grep -aE 'LD_PRELOAD|TORCH_MODULE_ATTR_FASTPATH|MIMALLOC' "$R/logs/"* 2>/dev/null | head -5

  echo
  echo "===== 4. 检查 .pth / _native.so 已装进 opt venv ====="
  docker exec "$CT" bash -lc '
    V=/opt/corex311-cpython-vllm/lib/python3.11/site-packages
    ls -l $V/torch_module_attr_fastpath.pth $V/torch_module_attr_fastpath/_native*.so 2>&1
    cat $V/torch_module_attr_fastpath.pth 2>/dev/null
  '
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
