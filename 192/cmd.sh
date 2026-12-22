#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读（只写提取 JSON 到日志，不删 trace）**。用 hg_self.py 对 192 torch 两段×3case rank0 trace 做 H 区间 self-time 归属。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 torch H 区间 self-time 归属（hg_self v2 排序版）"

  echo
  echo "===== 1. 部署 ====="
  mkdir -p "$A"
  cp -f "$DIR/hg_self.py" "$A/hg_self.py"
  echo "lines=$(wc -l < "$A/hg_self.py")"

  echo
  echo "===== 2. 容器内跑（env -u PYTHONPATH） ====="
  docker exec corex5-py311 bash -lc 'set -u
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
PY=/opt/corex311-cpython-vllm/bin/python3
for seg in tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
  for c in bs8_in1_out2048 bs8_in2048_out1 bs8_in1024_out1024; do
    f=$(ls $R/$seg/$c/trace/rank0*.gz 2>/dev/null | head -1)
    [ -n "$f" ] || { echo "MISS $seg $c"; continue; }
    echo "########## $seg $c ##########"
    t0=$(date +%s)
    env -u PYTHONPATH -u PYTHONHOME -u LD_PRELOAD "$PY" "$A/hg_self.py" "$f" 2>&1 | head -c 150000
    echo
    echo "(elapsed $(( $(date +%s) - t0 ))s)"
  done
done' 2>&1
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
