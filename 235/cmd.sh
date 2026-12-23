#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。base 9 case 运行期间只做轻量只读检查：进度、r14 dry-run（仅哈希/补丁可应用检查）、hugetext 来源。
#       不做编译、不导入 torch、不跑冒烟（避免与 base 争 CPU）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
PLUG=$H/plugins
VENV=/home/z00992651/opt/corex311
SP=$VENV/lib/python3.11/site-packages

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：base 运行期间轻量检查（不编译、不导入 torch）"
  echo

  echo "===== 1. base 9 case 进度 ====="
  tail -5 $H/scripts/litehost_perf/base_run.log 2>/dev/null
  echo "-- 进程 --"
  pgrep -af "vllmBench_lite_base|api_server" | head -3 || echo "无进程"
  echo "-- 结果目录 --"
  ls -lt $H/scripts/litehost_perf/vllmBench/ 2>/dev/null | head -5
  for d in $H/scripts/litehost_perf/vllmBench/base_*; do
    [ -d "$d" ] && echo "$d: $(ls "$d"/bs8_*.json 2>/dev/null | wc -l) json"
  done 2>/dev/null | head -5

  echo
  echo "===== 2. r14 dry-run（只读：哈希 + 补丁 --check，不写文件、不编译） ====="
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/plugins/r14/host-opt-pr-validation-20261106-r14
    sha256sum -c SHA256SUMS 2>&1 | grep -v ': OK' | head -5
    echo 'sha256 check done'
    python3 scripts/install.py --root $SP --dry-run 2>&1 | tail -3
  " 2>&1 | tail -10

  echo
  echo "===== 3. hugetext 来源确认（只读） ====="
  find /home /data /opt /usr/local -maxdepth 5 -iname "*hugetext*" 2>/dev/null | grep -vE "vllmBench" | head -10
  echo "-- 需要: hugetext_20261112.zip（pkg/setup.py, pkg/src/_hugetext.c, pkg/src/hugetext.py, root/sitecustomize.py）--"

  echo
  echo "===== 4. payload 目录现状（只读） ====="
  ls -la $PLUG 2>/dev/null | head -20
  ls -la $PLUG/r14/*/ 2>/dev/null | head -10

  echo
  echo "### 完成：base 运行期间轻量检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
