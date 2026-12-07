#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-corex5-py311}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "### 本轮只读：为 9-case 重采对齐口径，盘点 203 上可用的优化组件与 CPU 拓扑。"
  echo "### 不启服务、不写 run 目录、不跑 GPU、不装包。"

  echo
  echo "== 0. 基本状态 =="
  id
  df -h /home | tail -1
  echo "nproc=$(nproc)"
  echo "arch=$(uname -m) kernel=$(uname -r)"
  echo "itr_multi_compute_engine: $(cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown)"
  echo "container: $(docker inspect "$CT" --format '{{.State.Running}}' 2>/dev/null || echo missing)"
  echo
  echo "-- CPU / NUMA --"
  lscpu | grep -E '^CPU\(s\)|^NUMA|^Model name|^Socket' || true
  numactl -H 2>/dev/null | grep -E '^node [0-9]+ cpus|^available' || true
  echo
  echo "-- GPU PCI / NUMA --"
  command -v ixsmi >/dev/null && ixsmi --query-gpu=index,name,pci.bus_id --format=csv,noheader || echo "host ixsmi 不可用"
  for d in /sys/bus/pci/devices/*; do
    [[ "$(cat "$d/vendor" 2>/dev/null)" == "0x10ee" ]] || continue
    echo "gpu $(basename "$d") numa_node=$(cat "$d/numa_node" 2>/dev/null)"
  done

  echo
  echo "== 1. venv / 包（宿主机 + 容器） =="
  echo "-- host /opt --"
  ls -d /opt/corex311* 2>/dev/null || echo "（无）"
  echo "-- container /opt --"
  docker exec "$CT" bash -lc 'ls -d /opt/corex311* 2>/dev/null || echo "（无）"' 2>/dev/null || true
  echo "-- 每个 venv 的关键包 --"
  docker exec "$CT" bash -lc '
    for v in /opt/corex311*; do
      [[ -x "$v/bin/python3" ]] || continue
      echo "## $v"
      "$v/bin/python3" - <<PY 2>/dev/null
import importlib.metadata as m
for n in ("vllm","torch","torch-module-attr-fastpath","hotspot-opt","mimalloc"):
    try: print(f"  {n}={m.version(n)}")
    except Exception: print(f"  {n}=MISSING")
PY
    done' 2>/dev/null || true

  echo
  echo "== 2. 优化组件是否存在 =="
  for p in \
    /home/ssh_t/mimalloc-3.6.1/build/libmimalloc.so.3.6 \
    /home/z30059427/hugetext_20261112/root/sitecustomize.py \
    /home/qch/1201analysis/prefill_fuse/plugin/vllm_prefill_fuse/__init__.py \
    /home/qch/1204analysis/qkkv/plugin/vllm_qkkv_fuse/__init__.py ; do
    [[ -e "$p" ]] && echo "OK   $p" || echo "MISS $p"
  done
  echo "-- 其他可能的插件/脚本位置 --"
  find /home/qch -maxdepth 3 \( -name 'vllm_prefill_fuse' -o -name 'vllm_qkkv_fuse' -o -name 'vllmBench_lite_opt.sh' -o -name 'vllmBench_lite_base.sh' \) 2>/dev/null | head -20

  echo
  echo "== 3. 现有 bench 脚本与最近 run =="
  ls -l /home/qch/litehost_perf_opt/*.sh 2>/dev/null | head -20 || echo "（无 litehost_perf_opt）"
  ls -d /home/qch/opt203/runs/* 2>/dev/null || true
  tail -8 /home/qch/opt203/driver.log 2>/dev/null || true

  # ---- 命令结束 ----

} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
