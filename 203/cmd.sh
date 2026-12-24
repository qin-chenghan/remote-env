#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。203 容器现状（docker ps -a / 容器列表）、/opt 内容、opt203 与 203opt 结果、已有 opt 组件、venv。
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
  echo "### 只读：203 容器/venv/opt残留进一步确认"
  echo

  echo "===== 1. 所有容器（含 exited） ====="
  docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' 2>/dev/null | head -25
  echo "-- docker root --"
  docker info 2>/dev/null | grep -E "Docker Root Dir|Storage Driver" | head -3

  echo
  echo "===== 2. /opt 内容（宿主） ====="
  ls -la /opt 2>/dev/null | head -20
  ls -d /opt/corex311* /opt/python-3.11* /opt/cpython-vllm* 2>/dev/null

  echo
  echo "===== 3. 容器内 venv 与 vllm ====="
  for c in corex5-py311 corex5-v0.23.0; do
    if docker inspect "$c" >/dev/null 2>&1; then
      echo "-- container $c: $(docker inspect -f '{{.State.Status}}' "$c") --"
      docker exec "$c" bash -lc '
        ls -d /opt/corex311* 2>/dev/null
        ls /opt/corex311/bin/python* 2>/dev/null
        /opt/corex311/bin/python -V 2>&1 | head -1
        SP=/opt/corex311/lib/python3.11/site-packages
        for f in vllm/envs.py vllm/v1/worker/gpu_model_runner.py vllm/v1/attention/backends/ilu_flash_attn.py vllm/config/compilation.py vllm/model_executor/layers/logits_processor.py; do
          [ -f "$SP/$f" ] && echo "$(sha256sum "$SP/$f" | cut -d" " -f1)  $f" || echo "MISS  $f"
        done
        ls $SP | grep -iE "host_opt|torch_module_attr|hugetext|prefill_fuse|qkkv" | head
      ' 2>&1 | head -20
    fi
  done

  echo
  echo "===== 4. /home/qch/opt203 与 vllmBench/opt203, opt, 203opt ====="
  ls -la /home/qch/opt203 2>/dev/null | head -15
  echo "-- vllmBench/203opt --"
  ls -la /home/qch/scripts/litehost_perf/vllmBench/203opt 2>/dev/null | head -10
  echo "-- vllmBench/opt --"
  ls -la /home/qch/scripts/litehost_perf/vllmBench/opt 2>/dev/null | head -10
  echo "-- 结果里 summary 若有 --"
  for f in /home/qch/scripts/litehost_perf/vllmBench/203opt/summary.csv /home/qch/scripts/litehost_perf/vllmBench/opt/summary.csv; do
    [ -f "$f" ] && { echo "== $f"; head -3 "$f"; }
  done

  echo
  echo "===== 5. transfer 里的 zip 内容 ==="
  for z in /home/qch/transfer/opt.zip1 /home/qch/transfer/203opt.zip1; do
    echo "== $z =="
    file "$z" 2>/dev/null | cut -c1-120
    (unzip -l "$z" 2>/dev/null || tar tzf "$z" 2>/dev/null) | head -15
  done

  echo
  echo "===== 6. 已装工具 / litehost --"
  ls -la /home/qch/scripts/litehost_perf/ | head -30

  echo
  echo "### 完成：203 进一步确认"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
