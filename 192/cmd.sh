#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读为主（写提取 JSON 到日志）**。机器重启后容器可能已停：先看 docker 状态；改用宿主 python3 直接跑 lh_split/hg_self（纯 stdlib，不依赖容器/GPU）。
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
  echo "### 只读：宿主python3直接跑 lh_split + hg_self（不依赖容器）"

  echo
  echo "===== 1. 机器/容器状态（只读） ====="
  uptime
  docker ps -a --format '{{.Names}} {{.Status}}' 2>&1 | head -5 || echo "docker 不可用"
  which python3 && python3 --version
  ls "$A" 2>/dev/null | head -10

  echo
  echo "===== 2. litehost decode/prefill 拆分（宿主 python3） ====="
  for seg in tp2-base_20261218_175015 tp2-opt_20261220_150109; do
    for c in bs8_in1024_out1024 bs8_in1_out2048 bs8_in2048_out1; do
      d=$L/$seg/litehost/$c
      [ -d "$d" ] || { echo "MISS $d"; continue; }
      echo "--- $seg $c ---"
      python3 "$A/lh_split.py" "$d" 2>&1
    done
  done

  echo
  echo "===== 3. torch H self-time（宿主 python3；2 段 × 3 case，rank0） ====="
  for seg in tp2-torch-base_20261221_174100 tp2-torch-opt_20261221_184747; do
    for c in bs8_in1024_out1024 bs8_in1_out2048 bs8_in2048_out1; do
      f=$(ls $R/$seg/$c/trace/rank0*.gz 2>/dev/null | head -1)
      [ -n "$f" ] || { echo "MISS $seg $c"; continue; }
      echo "########## $seg $c ##########"
      t0=$(date +%s)
      python3 "$A/hg_self.py" "$f" 2>&1 | head -c 150000
      echo
      echo "(elapsed $(( $(date +%s) - t0 ))s)"
    done
  done
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
