#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 标记区间内所有 stdout/stderr 都会写入 tmp/<timestamp>.log。
# 本次：启动已退出的 cpu_moe 容器（12-25 下电重启后停止），在容器内跑 CPU-only 鲁棒性检查。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

WORK=/home/qch/moe-offload
SRC="$DIR/moe_offload"

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### script: 132 启动 cpu_moe 容器并在容器内跑 CPU-only 鲁棒性检查"
  echo

  echo "== 1. 部署脚本 =="
  cp -f "$SRC/cpu_only_bench.py" "$SRC/robust_bench.sh" "$WORK/"
  chmod +x "$WORK/robust_bench.sh"
  python3 -c "import ast; ast.parse(open('$WORK/cpu_only_bench.py').read()); print('syntax ok')"

  echo
  echo "== 2. 启动容器 cpu_moe =="
  timeout 60 docker start cpu_moe 2>&1 | head -5
  start_rc=${PIPESTATUS[0]}
  echo "start_rc=$start_rc"
  timeout 30 docker inspect -f 'status={{.State.Status}} running={{.State.Running}}' cpu_moe 2>&1 | head -2

  echo
  echo "== 3. 容器内环境确认 =="
  timeout 60 docker exec cpu_moe bash -lc 'python3 -V; python3 -c "import numpy; print(numpy.__version__)"' 2>&1 | head -5

  echo
  echo "== 4. 鲁棒性检查（容器内，ref vs a7） =="
  timeout 1800 docker exec cpu_moe bash -lc 'cd /home/qch/moe-offload && bash robust_bench.sh' 2>&1 \
    | grep -E "^====|^---|event|Error|Traceback|error|us/expert|perf|expert_ids" | head -200
  echo "robust_rc=${PIPESTATUS[0]}"

  echo
  echo "### 完成：容器内鲁棒性检查"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
