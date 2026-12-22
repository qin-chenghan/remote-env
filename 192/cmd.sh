#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读（只写提取 JSON 到日志，不删 trace）**。192 侧取：① torch trace H 区间 self-time 归属（hg_self）② litehost decode/prefill H/G 拆分（lh_split）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
L=/home/qch/scripts/litehost_perf/vllmBench-tp2
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 torch H self-time + litehost decode/prefill 拆分"

  echo
  echo "===== 1. 部署脚本 ====="
  mkdir -p "$A"
  cp -f "$DIR/hg_self.py" "$A/hg_self.py"
  cp -f "$DIR/lh_split.py" "$A/lh_split.py"
  echo "hg_self=$(wc -l < "$A/hg_self.py") lh_split=$(wc -l < "$A/lh_split.py")"
  ls "$L" 2>/dev/null
  ls "$L"/tp2-base_*/litehost 2>/dev/null | head -3

  echo
  echo "===== 2. litehost decode/prefill 拆分（3 case × base/opt） ====="
  docker exec corex5-py311 bash -lc 'set -u
A=/home/qch/scripts/litehost_perf/analysis
L=/home/qch/scripts/litehost_perf/vllmBench-tp2
PY=/opt/corex311-cpython-vllm/bin/python3
for seg in tp2-base_20261218_175015 tp2-opt_20261220_150109; do
  for c in bs8_in1024_out1024 bs8_in1_out2048 bs8_in2048_out1; do
    d=$L/$seg/litehost/$c
    [ -d "$d" ] || { echo "MISS $d"; continue; }
    echo "--- $seg $c ---"
    env -u PYTHONPATH -u PYTHONHOME "$PY" "$A/lh_split.py" "$d"
  done
done' 2>&1

  echo
  echo "===== 3. torch H self-time（2 段 × 3 case，rank0） ====="
  docker exec corex5-py311 bash -lc 'set -u
A=/home/qch/scripts/litehost_perf/analysis
R=/home/qch/scripts/litehost_perf/vllmBench-tp2-final
PY=/opt/corex311-cpython-vllm/bin/python3
for seg in tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
  for c in bs8_in1024_out1024 bs8_in1_out2048 bs8_in2048_out1; do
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
