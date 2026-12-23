#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**轻量**。部署 opt 脚本到 /home/qch/scripts/litehost_perf/vllmBench_lite_opt.sh（只放文件，不执行）；
#       bash -n 语法检查；dry-run 看 SERVER 行；查磁盘空间与 venv 体积（为复制 opt venv 做准备）。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

H=/home/qch
P=$H/scripts/litehost_perf
SRC="$DIR/payload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 轻量：部署 opt 脚本（只放文件）+ 语法检查 + dry-run"
  echo

  echo "===== 1. base 进度 ====="
  tail -3 $P/base_run.log 2>/dev/null

  echo
  echo "===== 2. 部署 opt 脚本 ====="
  cp -f "$SRC/vllmBench_lite_opt_235.sh" "$P/vllmBench_lite_opt.sh"
  chmod +x "$P/vllmBench_lite_opt.sh"
  ls -la "$P"/vllmBench_lite_*.sh
  echo "-- bash -n --"
  bash -n "$P/vllmBench_lite_opt.sh" && echo "syntax OK"

  echo
  echo "===== 3. dry-run（只打印 SERVER/CASES，不启动服务） ====="
  docker exec corex5-v0.23.0 bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    cd /home/qch/scripts/litehost_perf
    export HOST_DRY_RUN=1
    bash ./vllmBench_lite_opt.sh
  " 2>&1 | tail -15

  echo
  echo "===== 4. 磁盘与 venv 体积 ====="
  df -h /home | tail -2
  du -sh /home/z00992651/opt/corex311 /home/z00992651/opt/python-3.11.6 2>/dev/null
  ls -la /home/qch/opt 2>/dev/null || echo "no /home/qch/opt yet"

  echo
  echo "### 完成：opt 脚本就位（未执行）"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
