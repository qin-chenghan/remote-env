#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下面的标记区间。
# 本次：**只读**。诊断 opt 冒烟 "Python 或配套文件缺失"：activate 后环境变量、venv bin、lhctl.py。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

CT=corex5-v0.23.0

{
  echo "### server: $SERVER"
  echo "### host:   $(hostname 2>/dev/null || echo unknown)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：诊断 opt 冒烟 Python/配套缺失"
  echo

  echo "===== 1. venv bin 与 toolkit ====="
  ls -la /home/qch/opt/corex311-cpython-vllm/bin/ 2>/dev/null | head -12
  ls -la /home/qch/scripts/litehost_perf/lhctl.py 2>/dev/null
  echo "-- venv python 可用性 --"
  /home/qch/opt/corex311-cpython-vllm/bin/python3 -V 2>&1 | head -2
  /home/qch/opt/corex311-cpython-vllm/bin/python -V 2>&1 | head -2

  echo
  echo "===== 2. activate 后相关环境变量 ====="
  docker exec $CT bash -lc "
    unset PYTHONPATH PYTHONHOME
    export PYTHONNOUSERSITE=1
    source /home/z00992651/opt/corex311/bin/activate
    echo PREFIX=\${PREFIX:-<unset>}
    echo PYTHON_BIN=\${PYTHON_BIN:-<unset>}
    echo HOST_TOOLKIT=\${HOST_TOOLKIT:-<unset>}
    echo VIRTUAL_ENV=\${VIRTUAL_ENV:-<unset>}
    which python3
  " 2>&1 | tail -10

  echo
  echo "===== 3. activate 脚本里是否设置了这些 ====="
  grep -nE "PREFIX|PYTHON_BIN|HOST_TOOLKIT|VIRTUAL_ENV" /home/z00992651/opt/corex311/bin/activate 2>/dev/null | head -20

  echo
  echo "### 完成：诊断"
  # ---- 命令结束 ----
} 2>&1 | tee "$OUT"

rc=${PIPESTATUS[0]}
echo
echo "### exit: $rc"
echo "### log: $OUT"
exit "$rc"
