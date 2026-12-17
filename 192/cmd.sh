#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(部署，不启动)** + 只读磁盘盘点。部署 torch/ixsys 四份采集脚本，dry-run，并找出可腾空间。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
CT=corex5-py311
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入(部署，不启动)：192 torch/ixsys 四份采集脚本 + 磁盘盘点"

  echo
  echo "===== 1. 部署四份脚本 ====="
  for f in vllmBench_lite_final_torch_base.sh vllmBench_lite_final_torch_opt.sh \
           vllmBench_lite_final_ixsys_base.sh vllmBench_lite_final_ixsys_opt.sh; do
    if [ -f "$DIR/$f" ]; then
      cmp -s "$DIR/$f" "$D/$f" && { echo "UNCHANGED: $f"; continue; }
      cp -f "$DIR/$f" "$D/$f"; chmod +x "$D/$f"
      bash -n "$D/$f" && echo "deployed+syntax OK: $f" || echo "SYNTAX FAIL: $f"
    else
      echo "MISS in repo: $f"
    fi
  done
  ls -l "$D"/vllmBench_lite_final_*.sh

  echo
  echo "===== 2. 依赖路径检查 ====="
  for p in \
    /opt/corex311-cpython-vllm/bin/python3 \
    /opt/corex311/bin/python3 \
    /home/qch/plugins/prefill_fuse/vllm_prefill_fuse/__init__.py \
    /home/qch/plugins/qkkv/vllm_qkkv_fuse/__init__.py \
    /home/qch/plugins/qkkv/vllm_qkkv_fuse/kernel.py \
    /home/qch/plugins/hugetext/runtime/hugetext.py \
    /home/qch/plugins/hugetext/runtime/sitecustomize.py \
    /home/qch/plugins/hugetext/runtime/_hugetext.cpython-311-x86_64-linux-gnu.so \
    /home/qch/plugins/mimalloc/install/lib/libmimalloc.so.3.6 \
    /home/qch/plugins/ext_build \
    /home/qch/scripts/litehost_perf/procutil.py \
    /home/qch/scripts/litehost_perf/lhctl.py \
    /usr/local/corex/bin/ixsys; do
    [ -e "$p" ] && echo "OK   $p" || echo "MISS $p"
  done
  echo "--- 容器内可见性 ---"
  docker exec "$CT" bash -lc 'ls -l /usr/local/corex/bin/ixsys /home/qch/scripts/litehost_perf/procutil.py 2>&1 | head -3; env -u PYTHONPATH -u PYTHONHOME /opt/corex311-cpython-vllm/bin/python3 -c "import torch; print(\"torch\", torch.__version__)"' 2>&1

  echo
  echo "===== 3. 四份脚本 dry-run ====="
  for spec in torch_base torch_opt ixsys_base ixsys_opt; do
    echo "---- $spec ----"
    docker exec "$CT" bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_${spec}.sh" 2>&1 | tail -6
  done

  echo
  echo "===== 4. 磁盘盘点（只读） ====="
  df -h /home | tail -1
  echo "--- /home 一级 ---"
  du -sh /home/* 2>/dev/null | sort -h | tail -12
  echo "--- /home/qch ---"
  du -sh /home/qch/* 2>/dev/null | sort -h | tail -10
  echo "--- /home/docker ---"
  du -sh /home/docker 2>/dev/null
  echo "--- docker images ---"
  docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}' 2>/dev/null | head -10
  echo "--- 现有 1216/1217 结果大小 ---"
  du -sh /home/qch/scripts/litehost_perf/vllmBench/* 2>/dev/null | tail -5
  echo "--- /pgo tmpfs ---"
  docker exec "$CT" bash -lc 'df -h /pgo 2>/dev/null | tail -1'
  echo "--- 容器内可写盘 ---"
  docker exec "$CT" bash -lc 'df -h / /mnt /tmp /dev/shm 2>/dev/null | sort -u | tail -5'
  echo "--- GPU / 端口 ---"
  LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64 /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,memory.total --format=csv,noheader 2>&1 | head -4
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
