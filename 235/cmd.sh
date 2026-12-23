#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。探测容器 corex5-v0.23.0 内 Python/venv/vLLM/torch，以及 /home/qch/tools 结构、是否已有基线数据。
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
  echo "### 只读：容器与工具/数据进一步探测"
  echo

  echo "===== 1. 容器 corex5-v0.23.0 内环境 ====="
  docker exec corex5-v0.23.0 bash -lc '
    echo "-- python --"; which python3; python3 -V
    echo "-- /opt --"; ls -la /opt 2>/dev/null
    echo "-- venv candidates --"; ls -d /opt/*venv* /opt/corex* /opt/python* 2>/dev/null
    echo "-- vllm --"; python3 -c "import vllm; print(vllm.__version__, vllm.__file__)" 2>&1 | tail -2
    echo "-- torch --"; python3 -c "import torch; print(torch.__version__)" 2>&1 | tail -1
    echo "-- vllm_ascend / vllm_iluvatar --"; python3 -c "import importlib.util as u; print([m for m in (\"vllm_ascend\",\"vllm_iluvatar\",\"vllm_corex\") if u.find_spec(m)])" 2>&1 | tail -1
    echo "-- pip list vllm/torch --"; pip list 2>/dev/null | grep -iE "vllm|torch|corex|iluvatar|numpy" | head -20
    echo "-- env vars --"; env | grep -iE "VLLM|PYTHONPATH|LD_LIBRARY|COREX|ILUVATAR|HUGETEXT" | head -20
    echo "-- /home/qch visible in container? --"; ls /home/qch 2>&1 | head -10
    echo "-- container mounts --"; cat /proc/self/mountinfo 2>/dev/null | grep -E "qch|home|models" | head -10
  ' 2>&1 | head -80

  echo
  echo "===== 2. /home/qch/tools 结构 ====="
  find /home/qch/tools -maxdepth 3 -type d 2>/dev/null | head -40
  echo "-- 文件 --"
  ls -la /home/qch/tools 2>/dev/null | head -30
  echo "-- remote-env 顶层 --"
  ls -la /home/qch/tools/remote-env 2>/dev/null | head -30
  echo "-- env 目录 --"
  ls -la /home/qch/env 2>/dev/null | head -20
  cat /home/qch/env/set_proxy.sh 2>/dev/null | head -20

  echo
  echo "===== 3. 已有基线数据（更大范围） ====="
  find /home/qch/tools -maxdepth 5 \( -name "summary.csv" -o -name "*.report.txt" -o -name "session.json" \) 2>/dev/null | head -30
  echo "-- vllmBench 结果根目录 --"
  find /home/qch/tools -maxdepth 4 -type d -name "vllmBench*" 2>/dev/null | head -20
  echo "-- litehost 结果 --"
  find /home/qch/tools -maxdepth 4 -type d -name "*lite*" 2>/dev/null | head -20
  echo "-- /data 下 --"
  ls /data 2>/dev/null | head -20

  echo
  echo "===== 4. 插件与依赖（opt 需要） ====="
  ls -la /home/qch/tools/plugins 2>/dev/null | head -20 || echo "no plugins under tools"
  find /home/qch -maxdepth 4 -type d \( -name "plugins" -o -name "mimalloc" -o -name "hugetext" -o -name "prefill_fuse" -o -name "qkkv" \) 2>/dev/null | head -20
  echo "-- litehost_toolkit 内容 --"
  ls -la /home/qch/tools/remote-env/litehost_toolkit 2>/dev/null | head -40

  echo
  echo "===== 5. 容器列表 / 镜像 ====="
  docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | head -20

  echo
  echo "### 完成：235 进一步探测"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
