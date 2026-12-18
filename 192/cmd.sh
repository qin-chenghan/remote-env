#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 192 可用模型、litehost toolkit 是否支持 --ranks（TP2 需要）、脚本目录。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
D=/home/qch/scripts/litehost_perf

{
  echo "### server: $SERVER host=$(hostname) arch=$(uname -m)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：192 模型 / litehost toolkit ranks 支持 / 脚本"

  echo
  echo "===== 1. /home/models ====="
  ls -la /home/models/ 2>/dev/null
  du -sh /home/models/* 2>/dev/null
  echo "--- 184 上备份的模型（可回拷）---"
  ssh -o BatchMode=yes -o ConnectTimeout=8 root@141.61.11.184 'du -sh /home/models/141.61.11.192.bak/* 2>/dev/null' 2>/dev/null

  echo
  echo "===== 2. litehost toolkit 是否支持 --ranks ====="
  grep -n "ranks" "$D/lhctl.py" 2>/dev/null | head -8
  echo "--- analyze_litehost ---"
  grep -n "ranks" "$D/analyze_litehost.py" 2>/dev/null | head -5
  echo "--- lh_common ---"
  grep -n "ranks" "$D/lh_common.py" 2>/dev/null | head -5

  echo
  echo "===== 3. 脚本目录 ====="
  ls -la "$D" 2>/dev/null | grep -E "vllmBench|lhctl|analyze" | head -20

  echo
  echo "===== 4. 磁盘/GPU ====="
  df -h /home | tail -1
  export LD_LIBRARY_PATH=/usr/local/corex-5.0.0/lib64:${LD_LIBRARY_PATH:-}
  /usr/local/corex/bin/ixsmi --query-gpu=index,memory.used --format=csv,noheader 2>&1 | head -4
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
