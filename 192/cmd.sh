#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。base 9case 进度 + hotspot_opt 是否在 192 + gitcode 连通 + mimalloc/cmake 条件。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf
L=$D/base_run.log

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：base进度 + hotspot + gitcode + mimalloc条件"

  echo
  echo "===== 1. base 9case 进度 ====="
  docker exec "$CT" bash -lc "pgrep -af 'vllmBench_lite_base' | head -3"
  tail -6 "$L" 2>/dev/null
  echo "-- 已出 json 数 --"
  ls "$D"/vllmBench/1216-base_*/bs8_*.json 2>/dev/null | wc -l
  echo "-- 目录 --"; ls -d "$D"/vllmBench/1216-base_* 2>/dev/null

  echo
  echo "===== 2. hotspot_opt 是否在 192 venv ====="
  ls -d /opt/corex311/lib/python3.11/site-packages/hotspot_opt* 2>/dev/null || echo "宿主无（容器内再看）"
  docker exec "$CT" bash -lc 'ls -d /opt/corex311/lib/python3.11/site-packages/hotspot_opt* 2>/dev/null || echo "容器 /opt/corex311 里没有 hotspot_opt（干净）"'
  docker exec "$CT" bash -lc 'grep -rl hotspot /opt/corex311/lib/python3.11/site-packages/*.dist-info/entry_points.txt 2>/dev/null || echo "无 hotspot entry_point"'

  echo
  echo "===== 3. /home/qch/plugins 现状 ====="
  ls -ld /home/qch/plugins 2>&1 | head -2

  echo
  echo "===== 4. gitcode 连通性（直连/代理）====="
  timeout 8 curl -sI --max-time 6 https://gitcode.com 2>&1 | head -2 || echo "直连失败"
  (source /home/qch/env/set_proxy.sh 2>/dev/null; timeout 15 curl -sI --max-time 12 https://gitcode.com 2>&1 | head -2) || echo "代理失败"
  (source /home/qch/env/set_proxy.sh 2>/dev/null; timeout 25 git ls-remote https://gitcode.com/zhaolangchen1-beep/vllm-dev.git 2>&1 | head -3) || echo "ls-remote 失败"

  echo
  echo "===== 5. mimalloc / 大页 / PGO 条件 ====="
  echo "-- cmake/ninja/gcc --"
  docker exec "$CT" bash -lc 'which cmake ninja gcc g++ 2>/dev/null; cmake --version 2>/dev/null | head -1'
  echo "-- mimalloc 是否存在 --"
  ls -l /home/ssh_t/mimalloc-3.6.1/build/libmimalloc.so.3.6 2>/dev/null || echo "无 mimalloc"
  echo "-- hugetext 是否存在 --"
  ls -d /home/qch/plugins/hugetext /home/z30059427/hugetext* 2>/dev/null || echo "无 hugetext"
  echo "-- 2MB page 支持 --"
  cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null; grep -i huge /proc/meminfo 2>/dev/null | head -4
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
