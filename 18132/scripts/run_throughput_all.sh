#!/usr/bin/env bash
# 18132: 三阶段吞吐扫描（Qwen 128/128 → Qwen 1024/1024 → BERT 3 个 seq）
#   全部用已知 max bs（128/128:1360、1024/1024:173；BERT 2851/1425/712）。
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE=/home/qch/qwen_throughput
mkdir -p "$BASE"
echo "### run_throughput_all start $(date -u +%FT%TZ)"

echo "===== [1/3] Qwen 128/128 sweep ====="
MAXBS=1360 IN_LEN=128 OUT_LEN=128 CONC_LIST="64 128 256 512 768 1024 1200 1360" \
  OUTDIR="$BASE" bash "$HERE/qwen_throughput_sweep.sh"

echo
echo "===== [2/3] Qwen 1024/1024 sweep ====="
MAXBS=173 IN_LEN=1024 OUT_LEN=1024 CONC_LIST="16 32 64 96 128 160 173" \
  OUTDIR="$BASE" bash "$HERE/qwen_throughput_sweep.sh"

echo
echo "===== [3/3] BERT sweep ====="
OUTDIR=/home/qch/bert_throughput ITERS=10 bash "$HERE/bert_throughput_sweep.sh"

date -u +%FT%TZ > "$BASE/ALL_DONE"
echo "### run_throughput_all done $(date -u +%FT%TZ)"
