#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT="${CT:-corex5-py311}"
BASE="${BASE:-/home/qch/opt203}"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "### 本轮只读：回传 1205 两组的 host_summary（T/S/H/G）、config、插件加载标记。"
  echo "### 不启服务、不写 run 目录、不跑 GPU。"

  echo
  echo "== 0. 状态 =="
  id
  df -h /home | tail -1
  echo "itr_multi_compute_engine: $(cat /sys/module/iluvatar/parameters/itr_multi_compute_engine 2>/dev/null || echo unknown)"
  echo "container: $(docker inspect "$CT" --format '{{.State.Running}}' 2>/dev/null || echo missing)"
  du -sh "$BASE"/runs/* 2>/dev/null || true

  for g in base opt; do
    R="$BASE/runs/$g"
    [[ -d "$R" ]] || { echo "缺 $R，中止"; exit 1; }
    echo
    echo "================ $g ================"
    ls "$R" | tr '\n' ' '; echo
    echo "---- config.txt ----"
    cat "$R/config.txt" 2>/dev/null || echo "（缺 config.txt）"
    echo "---- host_summary/report.txt ----"
    cat "$R/host_summary/report.txt" 2>/dev/null || echo "（缺 host_summary/report.txt）"
    echo "---- host_summary/four_rank_totals.csv ----"
    cat "$R/host_summary/four_rank_totals.csv" 2>/dev/null || echo "（缺）"
    echo "---- host_summary/per_rank.csv ----"
    cat "$R/host_summary/per_rank.csv" 2>/dev/null || echo "（缺）"
    echo "---- plugin 标记（server.log） ----"
    grep -c "PREFILL_FUSE plugin enabled" "$R/logs/server.log" 2>/dev/null || true
    grep -c "QKKV_FUSE plugin enabled" "$R/logs/server.log" 2>/dev/null || true
    grep -iE "plugin enabled|hit|fallback" "$R/logs/server.log" 2>/dev/null | head -10 || true
  done

  echo
  echo "== driver 末尾 =="
  tail -15 "$BASE/driver.log" 2>/dev/null || true
  # ---- 命令结束 ----

} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
