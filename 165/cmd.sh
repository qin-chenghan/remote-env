#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：**只读**。确认 SGLang 0.5.18 中 SGLANG_SET_CPU_AFFINITY 的语义与相关实现，
#   用来判断 kpaffinity 插件把它视为「会覆盖 NUMA 绑定」是否正确。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-sglang-serve-new}"

{
  echo "### server: $SERVER"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 只读确认 SGLANG_SET_CPU_AFFINITY 语义"
  echo

  docker inspect "$CT" >/dev/null 2>&1 || { echo "!! 容器 $CT 不存在"; exit 2; }

  echo "== 0. 源码位置 =="
  docker exec "$CT" bash -lc 'ls -d /sgl-workspace/sglang/python 2>/dev/null || find / -maxdepth 4 -name "sglang" -type d 2>/dev/null | head -3' || true

  echo
  echo "== 1. 全仓 SET_CPU_AFFINITY 出现位置 =="
  docker exec "$CT" bash -lc 'grep -rn "SET_CPU_AFFINITY" --include="*.py" /sgl-workspace/sglang/python | head -40' || true

  echo
  echo "== 2. environ.py 中的定义（含默认值与注释） =="
  docker exec "$CT" bash -lc 'grep -rn -B6 -A6 "SET_CPU_AFFINITY" /sgl-workspace/sglang/python/sglang/srt/environ.py 2>/dev/null | head -50' || true

  echo
  echo "== 3. set_gpu_proc_affinity 实现 =="
  docker exec "$CT" bash -lc 'grep -rn "def set_gpu_proc_affinity" -A35 /sgl-workspace/sglang/python 2>/dev/null | head -50' || true

  echo
  echo "== 4. scheduler 中调用亲和性设置的位置 =="
  docker exec "$CT" bash -lc 'grep -n -B8 -A14 "SET_CPU_AFFINITY" /sgl-workspace/sglang/python/sglang/srt/managers/scheduler.py 2>/dev/null | head -45' || true

  echo
  echo "== 5. numactl 与进程内绑定的分支 =="
  docker exec "$CT" bash -lc 'grep -n -B4 -A12 "def numa_bind_to_node" /sgl-workspace/sglang/python/sglang/srt/utils/numa_utils.py 2>/dev/null | head -35' || true

  echo
  echo "== 6. NUMA_BIND_V2 相关分支 =="
  docker exec "$CT" bash -lc 'grep -rn "NUMA_BIND_V2" --include="*.py" /sgl-workspace/sglang/python | head -20' || true

  echo
  echo "### 日志: $OUT"
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
