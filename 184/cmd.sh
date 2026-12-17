#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。取 gcov_bridge.c 全文 + stage8b 采集/合并方式（merge_profile.py、s8b 目录）。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

A=/home/g30061491/cpy311_vllm_pgo_s8a_v1_g1_lto
C=/home/g30061491/cpy311_vllm_pgo_s8c_v1_v1_lto_build
R=/home/g30061491/cpy311_vllm_pgo

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：gcov_bridge.c + stage8b 采集/合并"

  echo
  echo "===== 1. gcov_bridge.c 全文 ====="
  cat "$A/gcov_bridge.c" 2>/dev/null

  echo
  echo "===== 2. s8b 目录 ====="
  ls -la /home/g30061491/ 2>/dev/null | grep -i 's8b'
  ls -la /home/g30061491/cpy311_vllm_pgo_s8b* 2>/dev/null | head -40

  echo
  echo "===== 3. merge_profile.py 关键（gcov-tool merge/用法）====="
  grep -nE 'gcov-tool|merge|GCOV|strip|ORDER|weight|def ' "$C/merge_profile.py" 2>/dev/null | head -50

  echo
  echo "===== 4. stage8b README/脚本（六角色采集）====="
  for d in /home/g30061491/cpy311_vllm_pgo_s8b*; do
    echo "-- $d --"; ls "$d" 2>/dev/null | head -20
    head -50 "$d/README.md" 2>/dev/null
  done

  echo
  echo "===== 5. 采集阶段哪个脚本管 reset/dump / GCOV_PREFIX ====="
  grep -rlE '_PyPGO_Reset|ProfileControl|GCOV_PREFIX' /home/g30061491/cpy311_vllm_pgo_s8*/*.py 2>/dev/null | head

  echo
  echo "===== 6. 主目录 install/V1 现状（产物形态） ====="
  ls "$R/install/V1" 2>/dev/null | head
  ls "$R/install/V1"/*/bin 2>/dev/null | head
  ls "$R/venvs/V1" 2>/dev/null | head
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
