#!/usr/bin/env bash
# 18132: din_mmoe GPU 最大 bs 探测（在 NGC rootfs 里，chroot 执行）
#   流程（同 32）：逐档上探 8k → 16k → 32k → 64k → 128k → 256k → 512k → 580k → 600k ...
#   每档 iters=1 判 OOM；找到边界后二分逼近（可选）；在最大稳定 bs 上 iters=30 出吞吐。
#   输出: /home/qch/mmoe_maxbs/probe.jsonl + summary
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTDIR=/home/qch/mmoe_maxbs
mkdir -p "$OUTDIR"
JSONL="$OUTDIR/probe.jsonl"
: > "$JSONL"

probe() { # B iters
  local B=$1 it=$2
  echo "-- probe B=$B iters=$it"
  # rootfs 内：$SCRIPTS(18132/) 挂到 /home/qch/scripts → 本脚本目录在 /home/qch/scripts/scripts/
  local out
  out=$(bash "$HERE/run_in_ngc_rootfs.sh" "python3 /home/qch/scripts/scripts/mmoe_gpu_probe.py $B $it" 2>&1)
  local rc=$?
  echo "$out" | grep -E '^\{' | tail -1 | tee -a "$JSONL"
  if [[ $rc -ne 0 && -z "$(echo "$out" | grep -E '^\{')" ]]; then
    echo "-- probe B=$B failed (no JSON), tail:"; echo "$out" | tail -5
    return 3
  fi
  return 0
}

echo "### mmoe gpu maxbs start $(date -u +%FT%TZ)"
echo "### gpu: $(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader | head -1)"

# 1. 逐档上探（从 8k 起）
STABLE=0
for B in 8000 16000 32000 64000 128000 256000 512000 580000 600000; do
  out=$(probe "$B" 1)
  rc=$?
  if echo "$out" | grep -q '"ok": true'; then STABLE=$B; else echo "OOM at B=$B"; break; fi
done
echo "STABLE=$STABLE"

# 2. 在 STABLE 与 下一个失败点之间二分（若失败点是 580k+1 起）
if [[ "$STABLE" -gt 0 ]]; then
  LO=$STABLE
  HI=$(( STABLE * 5 / 4 ))   # 上界先试 1.25×
  out=$(probe "$HI" 1); if echo "$out" | grep -q '"ok": true'; then
    LO=$HI; HI=$(( HI * 5 / 4 ))
    out=$(probe "$HI" 1); echo "$out" | grep -q '"ok": true' && LO=$HI
  fi
  # 若 HI 也 OOM → 二分 LO..HI
  local tol=$(( LO / 200 )); (( tol < 1 )) && tol=1
  while (( HI - LO > tol )); do
    MID=$(( (LO + HI) / 2 ))
    out=$(probe "$MID" 1)
    if echo "$out" | grep -q '"ok": true'; then LO=$MID; else HI=$MID; fi
  done
  echo "MAX_BS=$LO"
  # 3. 最大稳定点 30 次
  probe "$LO" 30
fi

echo
echo "### summary"
cat "$JSONL"
date -u +%FT%TZ > "$OUTDIR/done"
echo "### mmoe gpu maxbs done"
