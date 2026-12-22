#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**写入（只提取 JSON，不删 trace）**。用正则流式提取器 extract_torch_regex.py（纯标准库，无 ijson 依赖）提取 torch 两段×3case。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
R=$D/vllmBench-tp2-final
A=$D/analysis
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：正则流式提取 torch 2段×3case"

  echo
  echo "===== 1. 现状（确认没有旧提取进程残留） ====="
  pgrep -af 'extract_case|extract_torch' | head -5 || echo "(无提取进程)"
  docker exec corex5-py311 bash -lc "pgrep -af 'extract_case|extract_torch' | grep -v pgrep | head -5" || echo "(容器无提取进程)"
  free -g | head -2

  echo
  echo "===== 2. 部署 extract_torch_regex.py（纯标准库，不依赖 ijson/cffi） ====="
  mkdir -p "$A"
  cp -f "$DIR/extract_torch_regex.py" "$A/extract_torch_regex.py"
  echo "lines=$(wc -l < "$A/extract_torch_regex.py")"

  echo
  echo "===== 3. 容器内提取（env -u PYTHONPATH 防污染） ====="
  docker exec corex5-py311 bash -lc 'set -u
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
PY=/opt/corex311-cpython-vllm/bin/python3
for seg in tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
  echo
  echo "########## $seg ##########"
  for c in bs8_in1_out2048 bs8_in2048_out1 bs8_in1024_out1024; do
    cd_="$R/$seg/$c"
    [ -d "$cd_/trace" ] || { echo "MISS $cd_/trace"; continue; }
    echo "--- $seg/$c torch ---"
    t0=$(date +%s)
    env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD "$PY" "$A/extract_torch_regex.py" --torch "$cd_/trace" 2>&1 | head -c 80000
    echo
    echo "(elapsed $(( $(date +%s) - t0 ))s)"
  done
done' 2>&1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
