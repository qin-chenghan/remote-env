#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入(仅分析脚本+只读看 trace)**。部署 extract_case.py，对 192 base 128/128（ixsys+torch）提取指标。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf
AN=$D/analysis
IX=$D/vllmBench-final/1219-final-ixsys-base_20261217_183401/bs8_in128_out128/bs8_in128_out128.ixsys.ptrace
TBD=$D/vllmBench-final/1219-final-torch-base_20261217_174757/bs8_in128_out128/trace

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：部署 extract_case.py；对 192 base 128/128 提取 ixsys+torch 指标"

  echo
  echo "===== 1. 部署提取脚本 ====="
  mkdir -p "$AN"
  cp -f "$DIR/extract_case.py" "$AN/extract_case.py"
  ls -l "$AN/extract_case.py"
  python3 --version; python3 -c "import sqlite3,gzip,json; print('stdlib ok')"

  echo
  echo "===== 2. 输入文件检查 ====="
  ls -la "$IX" 2>&1
  ls -la "$TBD" 2>&1 | head -8

  echo
  echo "===== 3. ixsys 提取（只读 sqlite） ====="
  t0=$(date +%s)
  python3 "$AN/extract_case.py" --ixsys "$IX" --out "$AN/192_ixsys_base_128_128.json" 2>&1
  echo "[ixsys extract] elapsed=$(( $(date +%s) - t0 ))s"
  ls -l "$AN/192_ixsys_base_128_128.json" 2>&1
  cat "$AN/192_ixsys_base_128_128.json" 2>/dev/null

  echo
  echo "===== 4. torch 提取（解压读 rank trace，约几分钟） ====="
  t0=$(date +%s)
  python3 "$AN/extract_case.py" --torch "$TBD" --out "$AN/192_torch_base_128_128.json" 2>&1
  echo "[torch extract] elapsed=$(( $(date +%s) - t0 ))s"
  ls -l "$AN/192_torch_base_128_128.json" 2>&1
  cat "$AN/192_torch_base_128_128.json" 2>/dev/null

  echo
  echo "===== 5. 采集进度快照 ====="
  tail -6 "$D/final_base_run.log" 2>/dev/null
  tail -3 "$D/monitor_1219.log" 2>/dev/null
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
