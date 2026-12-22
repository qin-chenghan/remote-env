#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读/写入（仅提取 JSON，不删 trace）**。修正 PYTHONPATH 污染后，用流式 extract_torch_stream.py 提取 torch 两段×3 case。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修正PYTHONPATH后流式提取 torch"

  echo
  echo "===== 1. 确认干净 PYTHONPATH 下 ijson 可用（两套解释器都试） ====="
  docker exec corex5-py311 bash -lc 'for PY in /opt/corex311-cpython-vllm/bin/python3 /opt/corex311/bin/python3 python3; do echo "--- $PY"; env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD $PY -c "import sys,ijson;print(sys.version.split()[0], ijson.__file__, ijson.get_backend(getattr(ijson,\"backend\",None) or \"yajl2_c\"))" 2>&1 | tail -2; done'

  echo
  echo "===== 2. 跑提取（env -u PYTHONPATH；解释器自动选能 import ijson 的） ====="
  docker exec corex5-py311 bash -lc 'set -u
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
PY=/opt/corex311-cpython-vllm/bin/python3
env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD "$PY" -c "import ijson" 2>/dev/null || PY=python3
echo "chosen PY=$PY"
for seg in tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
  echo
  echo "########## $seg ##########"
  for c in bs8_in1_out2048 bs8_in2048_out1 bs8_in1024_out1024; do
    cd_="$R/$seg/$c"
    [ -d "$cd_/trace" ] || { echo "MISS $cd_/trace"; continue; }
    echo "--- $seg/$c torch ---"
    t0=$(date +%s)
    env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD "$PY" "$A/extract_torch_stream.py" --torch "$cd_/trace" 2>&1 | head -c 80000
    echo
    echo "(elapsed $(( $(date +%s) - t0 ))s)"
  done
done' 2>&1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
