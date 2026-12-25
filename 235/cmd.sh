#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。235 探测小模型/脚本/容器/磁盘/GPU，准备 TP2（Qwen3-8B-W8A8）采集。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### arch:   $(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：235 小模型 TP2 部署前置探测"
  echo

  echo "===== 1. 模型目录（找 8B / 小模型） ====="
  ls -d /home/models/* 2>/dev/null
  echo "-- 8B 相关 --"
  ls -ld /home/models/*8[Bb]* 2>/dev/null || echo "无 /home/models/*8B*"
  for d in /home/models/*8[Bb]*; do
    [ -d "$d" ] && { echo "== $d =="; ls -la "$d" | head -20; echo "-- config.json 关键项 --"; grep -E '"(model_type|architectures|num_hidden_layers|hidden_size|quant_method)"' "$d/config.json" 2>/dev/null | head; }
  done
  echo "-- 其他路径找 8B --"
  find /home/qch /home/z00992651 /home/model /home/hc -maxdepth 3 -iname '*8b*' 2>/dev/null | head -20

  echo
  echo "===== 2. 磁盘 / 内存 / GPU ====="
  df -h / /home /tmp 2>/dev/null
  free -g | head -3
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used,memory.total,temperature.gpu --format=csv 2>/dev/null || ixsmi 2>/dev/null | head -20
  echo "-- 8848 / 进程 --"
  ss -lnt 2>/dev/null | grep 8848 || echo "8848 free"
  pgrep -af 'vllm.entrypoints|api_server' | head -5 || true

  echo
  echo "===== 3. 容器 / venv ====="
  docker ps --format '{{.Names}}\t{{.Status}}\t{{.Image}}' 2>/dev/null | head -10
  docker exec corex5-v0.23.0 bash -lc '
    echo "-- python / vllm --"
    which python3; python3 -V
    ls -d /opt/corex311* /home/z00992651/opt/* /home/qch/opt/* 2>/dev/null
    /opt/corex311/bin/python3 -c "import vllm,torch;print(\"corex311 vllm\",vllm.__version__,\"torch\",torch.__version__)" 2>&1 | head -3
    /home/qch/opt/corex311-cpython-vllm/bin/python3 -c "import vllm,torch;print(\"pgo vllm\",vllm.__version__,\"torch\",torch.__version__)" 2>&1 | head -3
    echo "-- multi_engine --"
    cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown
    echo "-- GPU torch --"
    CUDA_VISIBLE_DEVICES=0,1 python3 -c "import torch;print(\"count\",torch.cuda.device_count(),\"avail\",torch.cuda.is_available())" 2>&1 | head -3
    echo "-- 容器内 /home/models --"
    ls /home/models 2>/dev/null | head -20
  ' 2>&1 | head -60

  echo
  echo "===== 4. 现有脚本 / 工具包 ====="
  ls -la /home/qch/scripts/litehost_perf/*.sh 2>/dev/null | head -30
  echo "-- toolkit --"
  ls /home/qch/scripts/litehost_perf/lhctl.py /home/qch/scripts/litehost_perf/liblitehost.so /home/qch/scripts/litehost_perf/bench_driver.py 2>/dev/null
  echo "-- 现有结果目录 --"
  ls -d /home/qch/scripts/litehost_perf/vllmBench* 2>/dev/null
  ls -dt /home/qch/scripts/litehost_perf/vllmBench/* 2>/dev/null | head -5
  ls -dt /home/qch/scripts/litehost_perf/vllmBench-final/* 2>/dev/null | head -5

  echo
  echo "===== 5. TP2 相关脚本是否存在 ====="
  ls /home/qch/scripts/litehost_perf/*tp2* /home/qch/scripts/litehost_perf/*TP2* 2>/dev/null || echo "无 tp2 脚本"
  echo
  echo "### 完成：235 前置探测"
} 2>&1 | tee "$OUT"
