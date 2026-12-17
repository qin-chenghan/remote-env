#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(部署脚本，不启动)**。部署 192 的 torch/ixsys 四份采集脚本，逐份 dry-run 验证。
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
  echo "### 写入(部署，不启动)：192 torch/ixsys 四份采集脚本"

  echo
  echo "===== 1. 部署四份脚本 ====="
  for f in vllmBench_lite_final_torch_base.sh vllmBench_lite_final_torch_opt.sh \
           vllmBench_lite_final_ixsys_base.sh vllmBench_lite_final_ixsys_opt.sh; do
    cp -f "$DIR/$f" "$D/$f"
    chmod +x "$D/$f"
    bash -n "$D/$f" && echo "syntax OK: $f" || echo "SYNTAX FAIL: $f"
  done
  ls -la "$D"/vllmBench_lite_final_*.sh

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
    if [ -e "$p" ]; then echo "OK   $p"; else echo "MISS $p"; fi
  done
  echo "--- 容器内可见性（/home 挂载 & 容器内 ixsys / python）---"
  docker exec "$CT" bash -lc 'ls -l /usr/local/corex/bin/ixsys /home/qch/scripts/litehost_perf/procutil.py | head -5; env -u PYTHONPATH -u PYTHONHOME /opt/corex311-cpython-vllm/bin/python3 -c "import torch; print(\"torch\", torch.__version__)"' 2>&1

  echo
  echo "===== 3. 四份脚本 dry-run ====="
  for spec in torch_base torch_opt ixsys_base ixsys_opt; do
    echo "---- $spec ----"
    docker exec "$CT" bash -lc "cd $D && HOST_DRY_RUN=1 bash ./vllmBench_lite_final_${spec}.sh" 2>&1 | tail -8
  done

  echo
  echo "===== 4. 磁盘/GPU/端口 现状 ====="
  df -h /home | tail -1
  echo "--- vllm 进程 ---"
  pgrep -af 'vllmBench|api_server' | head -5 || true
  ss -ltnp 2>/dev/null | grep 8848 || echo "8848 无监听"
  echo "--- 容器内 /pgo 可用 ---"
  docker exec "$CT" bash -lc 'df -h /pgo 2>/dev/null | tail -1'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
