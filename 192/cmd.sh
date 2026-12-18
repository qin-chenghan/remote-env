#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。列出所有带 ACSCtl 的设备（含 root port），用于 disable_acs_redir 参数。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：列出所有带 ACSCtl 的设备"

  echo
  echo "===== 1. 全部设备的 ACSCtl（非空才打印） ====="
  lspci -D -vvv 2>/dev/null | awk '
    /^[0-9a-f]{4}:/ {dev=$1}
    /ACSCtl:/ {print dev, $0}
  ' | head -40

  echo
  echo "===== 2. root port 与 switch 上游口 ====="
  for d in 0000:80:01.1 0000:e0:01.1 0000:81:00.0 0000:e1:00.0; do
    echo "-- $d --"
    lspci -s $d -vvv 2>/dev/null | grep -iE "^[0-9a-f]{2}:|ACSCtl|Access Control|LnkSta" | head -4
  done

  echo
  echo "===== 3. 下载进度 ====="
  du -sh /home/models/qwen3-8b-w8a8 2>/dev/null
  tail -1 /home/qch/dl_qwen3_8b_w8a8.log 2>/dev/null | tr '\r' '\n' | tail -1
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
